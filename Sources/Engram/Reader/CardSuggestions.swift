import AppKit
import PDFKit
import SwiftUI

// MARK: - 후보 찾기 (뒤에서 돈다)

enum SuggestionExtractor {
    /// 파일을 따로 열어 페이지 글자와 굵은 글씨를 읽는다. 화면의 문서와 페이지 수가 다르면 nil.
    static func run(url: URL, expectedPages: Int, skip: Set<Int>, existing: Set<String>) -> [CardSuggestion]? {
        guard let doc = PDFDocument(url: url), doc.pageCount == expectedPages else { return nil }
        var pages: [TermSuggester.PageText] = []
        for i in 0..<min(doc.pageCount, 800) where !skip.contains(i) {
            guard let page = doc.page(at: i), let attr = page.attributedString, attr.length > 0 else { continue }
            pages.append(TermSuggester.PageText(page: i, text: attr.string, emphasized: boldRuns(attr)))
        }
        return TermSuggester.suggest(pages: pages, existingAnswers: existing)
    }

    /// 굵은 글씨로 쓴 짧은 말. 줄 전체가 굵으면 제목이라 뺀다.
    static func boldRuns(_ s: NSAttributedString) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        let ns = s.string as NSString
        s.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { value, range, _ in
            guard let font = value as? NSFont, isBold(font) else { return }
            let run = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            let line = ns.substring(with: ns.lineRange(for: range)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...40).contains(run.count), run.count < line.count, seen.insert(run).inserted else { return }
            out.append(run)
        }
        return out
    }

    private static func isBold(_ font: NSFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.bold) { return true }
        // PDF 에 묻힌 글꼴은 특성이 비어 있는 일이 많아 이름으로도 본다 (예: ABCDEF+NanumGothicBold)
        let name = font.fontName.lowercased()
        return ["bold", "black", "heavy", "semibold", "demibold"].contains { name.contains($0) }
    }
}

// MARK: - 위쪽 알림

struct CardSuggestionBanner: View {
    let count: Int
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.badge.star")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("이 문서에서 용어·정의 \(count)개를 찾았어요").font(.callout.weight(.semibold))
                Text("빈칸 카드로 만들 것만 골라요. 고르지 않으면 아무것도 만들지 않아요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("골라서 카드 만들기", action: onOpen)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("닫기 (더 보기 메뉴의 '카드 후보 보기'에서 언제든 열 수 있어요)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }
}

// MARK: - 고르는 창

struct CardSuggestionsSheet: View {
    @ObservedObject var controller: ReaderController
    @Environment(\.dismiss) private var dismiss

    private var items: [CardSuggestion] { controller.suggestions ?? [] }
    private var picked: [CardSuggestion] { items.filter { controller.suggestionPicks.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 420, idealHeight: 560)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("카드 후보").font(.title3.bold())
            Text("정의 문장과 굵은 글씨에서 찾은 용어예요. 고른 것만 직접 칠한 것처럼 형광펜과 빈칸 카드가 돼요.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    @ViewBuilder
    private var content: some View {
        if controller.suggestionsLoading || controller.suggestions == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text("문서를 읽는 중…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("찾은 후보가 없어요").font(.headline)
                Text("'…란', '…을 말한다', '… is defined as' 같은 정의 문장이나 굵은 글씨가 있으면 찾아요.\n필요한 곳은 직접 칠해서 카드로 만들 수 있어요.")
                    .multilineTextAlignment(.center)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(pages, id: \.self) { page in
                    Section {
                        ForEach(items.filter { $0.page == page }) { item in
                            row(item)
                        }
                    } header: {
                        HStack {
                            Text("\(page + 1)쪽")
                            Spacer()
                            Button("이 쪽 보기") { show(page) }
                                .buttonStyle(.link)
                                .font(.caption)
                                .help("창을 닫고 이 쪽으로 가요. 고른 것은 그대로 남아요.")
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var pages: [Int] {
        Array(Set(items.map(\.page))).sorted()
    }

    private func row(_ item: CardSuggestion) -> some View {
        let on = Binding(
            get: { controller.suggestionPicks.contains(item.id) },
            set: { picked in
                if picked { controller.suggestionPicks.insert(item.id) } else { controller.suggestionPicks.remove(item.id) }
            }
        )
        return Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.term).font(.body.weight(.semibold))
                    Text(item.kind.label)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(item.mark.color.opacity(0.35), in: Capsule())
                }
                Text(item.front)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
        .toggleStyle(.checkbox)
    }

    private var footer: some View {
        HStack {
            if !items.isEmpty {
                Button(picked.count == items.count ? "모두 해제" : "모두 고르기") {
                    if picked.count == items.count {
                        controller.suggestionPicks.removeAll()
                    } else {
                        controller.suggestionPicks = Set(items.map(\.id))
                    }
                }
            }
            Spacer()
            Button("닫기") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(picked.isEmpty ? "카드 만들기" : "고른 \(picked.count)개로 카드 만들기") {
                let chosen = picked
                dismiss()
                controller.addSuggestedCards(chosen)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(picked.isEmpty)
        }
        .padding(14)
    }

    private func show(_ page: Int) {
        dismiss()
        if let p = controller.document.page(at: page) { controller.go(to: p) }
    }
}
