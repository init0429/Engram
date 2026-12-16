import AppKit
import PDFKit
import SwiftUI

// MARK: - 후보 찾기 (뒤에서 돈다)

enum SuggestionExtractor {
    /// 파일을 따로 열어 페이지 글자와 굵은 글씨를 읽는다. 화면의 문서와 페이지 수가 다르면 nil.
    static func run(url: URL, expectedPages: Int, skip: Set<Int>, existing: Set<String>) -> [CardSuggestion]? {
        guard let pages = pages(url: url, expectedPages: expectedPages, skip: skip) else { return nil }
        return TermSuggester.suggest(pages: pages, existingAnswers: existing)
    }

    /// 쪽마다 글자와 굵은 글씨 (필기 쪽은 뺀다)
    static func pages(url: URL, expectedPages: Int, skip: Set<Int>) -> [TermSuggester.PageText]? {
        guard let doc = PDFDocument(url: url), doc.pageCount == expectedPages else { return nil }
        var pages: [TermSuggester.PageText] = []
        for i in 0..<min(doc.pageCount, 800) where !skip.contains(i) {
            guard let page = doc.page(at: i), let attr = page.attributedString, attr.length > 0 else { continue }
            pages.append(TermSuggester.PageText(page: i, text: attr.string, emphasized: boldRuns(attr)))
        }
        return pages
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
    enum Tab: Hashable { case rules, ai }

    @ObservedObject var controller: ReaderController
    @ObservedObject private var study = StudySettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .rules

    private var items: [CardSuggestion] { controller.suggestions ?? [] }
    private var picked: [CardSuggestion] { items.filter { controller.suggestionPicks.contains($0.id) } }
    private var aiItems: [AssistantCandidate] { controller.aiCandidates ?? [] }
    private var aiPicked: [AssistantCandidate] { aiItems.filter { controller.aiPicks.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch tab {
            case .rules: content
            case .ai: aiContent
            }
            Divider()
            footer
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 420, idealHeight: 560)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("카드 후보").font(.title3.bold())
                Spacer()
                Picker("", selection: $tab) {
                    Text("규칙으로 찾은 것").tag(Tab.rules)
                    Text("AI 후보").tag(Tab.ai)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Text(tab == .rules
                 ? "정의 문장과 굵은 글씨에서 찾은 용어예요. 고른 것만 직접 칠한 것처럼 형광펜과 빈칸 카드가 돼요."
                 : "AI가 정의 문장 모양이 아닌 설명에서도 빈칸과 응용 질문을 찾아요. 후보마다 근거가 된 원문 쪽과 문장을 달아요. 고른 것만 카드가 돼요.")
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
                Text("'…란', '…을 말한다', '… is defined as' 같은 정의 문장이나 굵은 글씨가 있으면 찾아요.\n필요한 곳은 직접 칠하거나 'AI 후보'에서 더 찾아볼 수 있어요.")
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
                        pageHeader(page)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func pageHeader(_ page: Int) -> some View {
        HStack {
            Text("\(page + 1)쪽")
            Spacer()
            Button("이 쪽 보기") { show(page) }
                .buttonStyle(.link)
                .font(.caption)
                .help("창을 닫고 이 쪽으로 가요. 고른 것은 그대로 남아요.")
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

    // MARK: AI

    @ViewBuilder
    private var aiContent: some View {
        if controller.aiLoading {
            VStack(spacing: 10) {
                ProgressView(value: controller.aiProgress)
                    .frame(width: 220)
                Text("\(study.assistantLabel)로 문서를 읽는 중…").foregroundStyle(.secondary)
                Button("그만두기") { controller.cancelAssistant() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if controller.aiCandidates == nil {
            aiStart
        } else {
            VStack(spacing: 0) {
                if let note = controller.aiNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if aiItems.isEmpty {
                    VStack(spacing: 8) {
                        Text("새로 찾은 후보가 없어요").font(.headline)
                        Button("다시 찾기") { controller.findWithAssistant() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(aiPages, id: \.self) { page in
                            Section {
                                ForEach(aiItems.filter { $0.page == page }) { aiRow($0) }
                            } header: {
                                pageHeader(page)
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
        }
    }

    private var aiStart: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)
            Text("\(study.assistantLabel)로 후보 찾기").font(.headline)
            if study.aiChoice == .claude, study.claudeBlocker == nil, let estimate = controller.assistantEstimate() {
                Text("이 문서를 \(estimate.calls)번에 나눠 보내요. 예상 비용 약 \(AssistantCost.label(estimate.dollars)) (\(study.claudeModel.label))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if study.aiChoice != .claude {
                Text(OnDeviceStatus.current.isAvailable ? "문서가 기기 밖으로 나가지 않아요." : OnDeviceStatus.current.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let error = controller.aiError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("찾기") { controller.findWithAssistant() }
                    .buttonStyle(.borderedProminent)
                    .disabled(study.claudeBlocker != nil)
                Button("설정 › AI…") { openAISettings() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var aiPages: [Int] {
        Array(Set(aiItems.map(\.page))).sorted()
    }

    private func aiRow(_ item: AssistantCandidate) -> some View {
        let on = Binding(
            get: { controller.aiPicks.contains(item.id) },
            set: { picked in
                if picked { controller.aiPicks.insert(item.id) } else { controller.aiPicks.remove(item.id) }
            }
        )
        return Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.kind == .cloze ? item.term : item.question)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.kind.label)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                if item.kind == .question {
                    Text("답: " + item.answer)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(item.front)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label("\(item.page + 1)쪽 · “\(item.quote)”", systemImage: "quote.opening")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 2)
        }
        .toggleStyle(.checkbox)
    }

    private func openAISettings() {
        UserDefaults.standard.set("ai", forKey: "settingsTab")
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    // MARK: 아래

    private var footer: some View {
        HStack {
            switch tab {
            case .rules:
                if !items.isEmpty {
                    Button(picked.count == items.count ? "모두 해제" : "모두 고르기") {
                        if picked.count == items.count {
                            controller.suggestionPicks.removeAll()
                        } else {
                            controller.suggestionPicks = Set(items.map(\.id))
                        }
                    }
                }
            case .ai:
                if !aiItems.isEmpty {
                    Button(aiPicked.count == aiItems.count ? "모두 해제" : "모두 고르기") {
                        if aiPicked.count == aiItems.count {
                            controller.aiPicks.removeAll()
                        } else {
                            controller.aiPicks = Set(aiItems.map(\.id))
                        }
                    }
                }
            }
            Spacer()
            Button("닫기") { dismiss() }
                .keyboardShortcut(.cancelAction)
            makeButton
        }
        .padding(14)
    }

    @ViewBuilder
    private var makeButton: some View {
        switch tab {
        case .rules:
            Button(picked.isEmpty ? "카드 만들기" : "고른 \(picked.count)개로 카드 만들기") {
                let chosen = picked
                dismiss()
                controller.addSuggestedCards(chosen)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(picked.isEmpty)
        case .ai:
            Button(aiPicked.isEmpty ? "카드 만들기" : "고른 \(aiPicked.count)개로 카드 만들기") {
                let chosen = aiPicked
                dismiss()
                controller.addAssistantCards(chosen)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(aiPicked.isEmpty)
        }
    }

    private func show(_ page: Int) {
        dismiss()
        if let p = controller.document.page(at: page) { controller.go(to: p) }
    }
}

extension StudySettings {
    /// 지금 찾기에 쓸 도우미 이름
    var assistantLabel: String {
        switch aiChoice {
        case .rules: return "규칙"
        case .claude where claudeBlocker == nil: return "Claude"
        default: return OnDeviceStatus.current.isAvailable ? "기기 안 AI" : "규칙"
        }
    }
}
