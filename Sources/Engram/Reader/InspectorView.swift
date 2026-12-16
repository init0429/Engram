import AppKit
import SwiftUI

/// 오른쪽 "정리" 패널: 지금 페이지에 대한 생성(요약)·카드·메타인지 정보를 한곳에.
struct InspectorView: View {
    @ObservedObject var controller: ReaderController
    @ObservedObject var clock: ReadingClock
    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState
    @ObservedObject private var settings = StudySettings.shared
    @FocusState private var summaryFocused: Bool

    private var page: Int { controller.currentPage }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                summarySection
                cardsSection
                attentionSection
                if !controller.confusions.isEmpty { confusionSection }
                if !controller.notes.isEmpty { notesSection }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: 머리

    private var header: some View {
        let secs = clock.pageSeconds[page] ?? 0
        let docDue = store.dueCount(docID: controller.docID)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("p. \(page + 1)").font(.title2.bold())
                Text("/ \(controller.pageCount)").foregroundStyle(.secondary)
                Spacer()
                Label(formatDuration(secs), systemImage: "clock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("이 페이지에 실제로 머문 시간")
            }
            if settings.subjectStages { subjectMenu }
            if docDue > 0 {
                Button {
                    app.startReview(docID: controller.docID)
                } label: {
                    Label("이 문서 복습 \(docDue)장", systemImage: "rectangle.stack")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    /// 이 문서의 과목 — 과목마다 복습 단계가 달라진다
    private var subjectMenu: some View {
        let s = store.subject(ofDoc: controller.docID)
        return Menu {
            SubjectPicker(subject: Binding(
                get: { store.subject(ofDoc: controller.docID) },
                set: { store.setSubject($0, forDoc: controller.docID) }
            ))
            .pickerStyle(.inline)
        } label: {
            Label(s.map { "과목: \($0.label)" } ?? "과목 정하기", systemImage: s?.symbol ?? "graduationcap")
                .font(.callout)
                .foregroundStyle(s?.color ?? Color.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(s.map { "복습: " + $0.steps.joined(separator: " → ") }
              ?? "과목을 정하면 그 과목에 맞는 복습 단계로 풀어요. 안 정하면 기본 복습이에요.")
    }

    // MARK: 내 말로 요약 (생성 효과)

    private var summarySection: some View {
        let binding = Binding<String>(
            get: { store.document(controller.docID)?.pageSummaries[page] ?? "" },
            set: { value in
                let p = page
                store.updateDocument(controller.docID) {
                    $0.pageSummaries[p] = value.isEmpty ? nil : value
                }
                if value.trimmingCharacters(in: .whitespacesAndNewlines).count >= 5 {
                    Tutorial.shared.complete(.summary)
                }
            }
        )
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle("내 말로 한 줄", systemImage: "text.quote")
            ZStack(alignment: .topLeading) {
                TextEditor(text: binding)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 70, maxHeight: 140)
                    .padding(6)
                    .focused($summaryFocused)
                if binding.wrappedValue.isEmpty {
                    Text(settings.coverWhileSummarizing
                         ? "누르면 페이지가 덮여요. 보지 말고 떠올려서 이 페이지 내용을 한 줄로 써 보세요."
                         : "문서를 보지 말고 이 페이지 내용을 한 줄로 써 보세요.")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor.opacity(controller.covering ? 0.7 : 0), lineWidth: 1.5)
            )
            if controller.covering {
                Text("다 쓰면 왼쪽의 '다 썼어요'를 누르세요 (⌘↩)")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .onChange(of: summaryFocused) { _, focused in
            if focused { controller.beginCover() }
        }
    }

    // MARK: 카드

    private var cardsSection: some View {
        let cards = store.cards(docID: controller.docID).filter { $0.page == page }
        let testable = cards.filter { !$0.isSuspended }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle("이 페이지 카드 \(cards.count)", systemImage: "rectangle.stack")
                Spacer()
                if !testable.isEmpty {
                    Button("먼저 풀어 보기") {
                        app.startCram(cardIDs: testable.map(\.id), title: "p.\(page + 1) 먼저 떠올리기",
                                      returnTo: controller.docID, pretest: true)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("다시 읽기 전에 이 페이지 카드부터 떠올려 봐요. 복습 일정은 바뀌지 않아요.")
                }
            }
            if cards.isEmpty {
                Text("핵심이나 정의 형광펜, 가리개(O), 질문(Q)으로 카드를 만들 수 있어요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(cards) { card in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: card.symbol)
                            .foregroundStyle(Color(nsColor: card.tint))
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.summary).lineLimit(2)
                            Text(Scheduler.dueLabel(card))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            controller.deleteCard(card)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("카드 삭제")
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                    .contentShape(Rectangle())
                    .onTapGesture { controller.go(toPage: card.page, rect: card.rect) }
                }
            }
        }
    }

    // MARK: 주의 지도 (메타인지)

    private var attentionSection: some View {
        let seconds = clock.pageSeconds
        let skimmed = seconds.filter { $0.value > 0 && $0.value < 8 && $0.key != page }.keys.sorted()
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("페이지별 읽은 시간", systemImage: "chart.bar.xaxis")
            AttentionMap(seconds: seconds, pageCount: controller.pageCount, current: page) { p in
                controller.go(toPage: p)
            }
            .frame(height: 54)
            HStack {
                Text("총 \(formatDuration(seconds.values.reduce(0, +)))")
                Spacer()
                Text("막대를 누르면 그 페이지로 가요").foregroundStyle(.tertiary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !skimmed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("금방 넘긴 페이지 \(skimmed.count)개")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    FlowChips(items: Array(skimmed.prefix(14))) { p in
                        controller.go(toPage: p)
                    }
                }
            }
        }
    }

    // MARK: 헷갈린 곳

    private var confusionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("헷갈린 곳 \(controller.confusions.count)", systemImage: "exclamationmark.bubble")
            Text("내 말로 설명해 보면 어디를 모르는지 드러나요. 설명은 카드가 돼요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(controller.confusions) { item in
                VStack(alignment: .trailing, spacing: 2) {
                    IndexRow(page: item.page, text: item.text, tint: Mark.confusion.color) {
                        controller.go(toPage: item.page, rect: item.rect)
                    }
                    Button("설명해 보기") { controller.explain(item) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("질문과 메모 \(controller.notes.count)", systemImage: "questionmark.bubble")
            ForEach(controller.notes) { item in
                IndexRow(page: item.page, text: item.text, tint: .purple) {
                    controller.go(toPage: item.page, rect: item.rect)
                }
            }
        }
    }
}

// MARK: - 부품

struct SectionTitle: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

struct IndexRow: View {
    let page: Int
    let text: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Text("p.\(page + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(tint)
                    .frame(width: 38, alignment: .leading)
                Text(text.isEmpty ? "(텍스트 없음)" : text)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct AttentionMap: View {
    let seconds: [Int: Double]
    let pageCount: Int
    let current: Int
    let onSelect: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let n = max(pageCount, 1)
            let maxV = max(seconds.values.max() ?? 0, 30)
            Canvas { ctx, size in
                let w = size.width / CGFloat(n)
                let gap: CGFloat = w > 3 ? 1 : 0
                for i in 0..<n {
                    let v = seconds[i] ?? 0
                    let h = max(2, CGFloat(v / maxV) * size.height)
                    let r = CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(w - gap, 0.6), height: h)
                    let color: Color
                    if i == current {
                        color = .accentColor
                    } else if v == 0 {
                        color = .primary.opacity(0.08)
                    } else if v < 8 {
                        color = .orange.opacity(0.6)
                    } else {
                        color = .primary.opacity(0.35)
                    }
                    ctx.fill(Path(roundedRect: r, cornerRadius: min(1.5, w / 3)), with: .color(color))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                let i = Int(location.x / geo.size.width * CGFloat(n))
                onSelect(min(max(i, 0), n - 1))
            }
        }
    }
}

struct FlowChips: View {
    let items: [Int]
    let onTap: (Int) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 4)], alignment: .leading, spacing: 4) {
            ForEach(items, id: \.self) { p in
                Button("p.\(p + 1)") { onTap(p) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds)
    if s < 60 { return "\(s)초" }
    if s < 3600 { return "\(s / 60)분" }
    return "\(s / 3600)시간 \((s % 3600) / 60)분"
}
