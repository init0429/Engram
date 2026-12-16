import AppKit
import SwiftUI

/// 모든 카드를 한곳에서 — 찾고, 고치고, 보류하고, 잘 안 외워지는 카드를 골라낸다.
struct CardLibraryView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store

    enum Filter: String, CaseIterable, Identifiable {
        case all, due, new, leech, missed, suspended
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "전체"
            case .due: return "복습할 카드"
            case .new: return "새 카드"
            case .leech: return "자주 틀림"
            case .missed: return "틀린 문제"
            case .suspended: return "보류"
            }
        }
    }

    enum SortKey: String, CaseIterable, Identifiable {
        case due, created, lapses, page
        var id: String { rawValue }
        var label: String {
            switch self {
            case .due: return "다음 복습 순"
            case .created: return "최근 만든 순"
            case .lapses: return "많이 틀린 순"
            case .page: return "문서 순 (위에서부터)"
            }
        }
    }

    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var docFilter: UUID?
    @State private var sort: SortKey = .due
    @State private var selection: UUID?
    @State private var editing: Card?

    /// 문제 카드마다 틀린 횟수 (틀린 문제 모음)
    private var misses: [UUID: Int] { ProblemReview.missCounts(cards: store.cards, log: store.reviewLog) }

    private var rows: [Card] {
        let now = Date()
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let missCount = filter == .missed ? misses : [:]
        var list = store.cards.filter { c in
            if let d = docFilter {
                if c.docID != d { return false }
            } else if store.isPractice(c.docID) {
                return false
            }
            switch filter {
            case .all: break
            case .due: if c.isSuspended || c.srs.phase == .new || c.srs.due > now { return false }
            case .new: if c.srs.phase != .new || c.isSuspended { return false }
            case .leech: if !c.isLeech { return false }
            case .missed: if c.problem == nil || (missCount[c.id] ?? 0) < 2 { return false }
            case .suspended: if !c.isSuspended { return false }
            }
            if q.isEmpty { return true }
            return c.prompt.lowercased().contains(q) || c.answer.lowercased().contains(q)
        }
        switch sort {
        case .due: list.sort { $0.srs.due < $1.srs.due }
        case .created: list.sort { $0.createdAt > $1.createdAt }
        case .lapses: list.sort { ($0.srs.lapses, $0.srs.reps) > ($1.srs.lapses, $1.srs.reps) }
        case .page:
            list = ReviewQueue.positionSorted(list, rank: ReviewQueue.documentRank(store))
        }
        return list
    }

    var body: some View {
        let list = rows
        HSplitView {
            VStack(spacing: 0) {
                filterBar
                Divider()
                if list.isEmpty {
                    ContentUnavailableView("카드가 없어요", systemImage: "square.stack.3d.up.slash",
                                           description: Text(query.isEmpty ? "형광펜(핵심, 정의)이나 가리개, 질문으로 카드를 만들 수 있어요." : "다른 검색어로 찾아보세요."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Table(list, selection: $selection) {
                        TableColumn("") { c in
                            Image(systemName: c.symbol)
                                .foregroundStyle(Color(nsColor: c.tint))
                        }
                        .width(22)
                        TableColumn("내용") { c in
                            HStack(spacing: 6) {
                                if c.isLeech {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                        .help("\(c.srs.lapses)번 틀린 카드")
                                }
                                Text(c.summary)
                                    .lineLimit(1)
                                    .foregroundStyle(c.isSuspended ? Color.secondary : Color.primary)
                            }
                        }
                        TableColumn("문서") { c in
                            Text("\(store.document(c.docID)?.title ?? "—") p.\(c.page + 1)")
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 90, ideal: 160)
                        TableColumn("다음 복습") { c in
                            Text(c.isSuspended ? "보류" : Scheduler.dueLabel(c))
                                .monospacedDigit()
                                .foregroundStyle(c.srs.due <= Date() && !c.isSuspended ? Color.accentColor : Color.secondary)
                        }
                        .width(min: 70, ideal: 84)
                        TableColumn("틀림") { c in
                            Text("\(c.srs.lapses)")
                                .monospacedDigit()
                                .foregroundStyle(c.isLeech ? Color.orange : Color.secondary)
                        }
                        .width(40)
                    }
                }
            }
            .frame(minWidth: 460)

            Group {
                if let id = selection, let card = store.card(id: id) {
                    CardDetailView(card: card, onEdit: { editing = card })
                } else {
                    ContentUnavailableView("카드를 고르세요", systemImage: "hand.point.left",
                                           description: Text("카드를 누르면 자세한 정보를 볼 수 있어요."))
                }
            }
            .frame(minWidth: 300, idealWidth: 360, maxWidth: 480, maxHeight: .infinity)
        }
        .navigationTitle("카드 보관함")
        .navigationSubtitle("\(list.count)장")
        .searchable(text: $query, placement: .toolbar, prompt: "카드 내용 찾기")
        .sheet(item: $editing) { card in
            CardEditSheet(card: card)
                .environmentObject(app)
                .environmentObject(store)
        }
    }

    private var filterBar: some View {
        VStack(spacing: 8) {
            Picker("상태", selection: $filter) {
                ForEach(Filter.allCases) { f in Text(f.label).tag(f) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)

            if filter == .missed {
                missedBar
            }

            HStack(spacing: 10) {
                Picker("문서", selection: $docFilter) {
                    Text("모든 문서").tag(UUID?.none)
                    Divider()
                    ForEach(store.documents) { d in Text(d.title).tag(UUID?.some(d.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: 240)

                Spacer()

                Picker("정렬", selection: $sort) {
                    ForEach(SortKey.allCases) { k in Text(k.label).tag(k) }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

extension CardLibraryView {
    /// 두 번 이상 틀린 문제: 일정과 상관없이 다시 풀기, 틀린 이유 모아 보기
    @ViewBuilder
    var missedBar: some View {
        let missed = ProblemReview.repeatedMisses(cards: store.realCards.filter {
            docFilter == nil || $0.docID == docFilter
        }, log: store.reviewLog)
        let reasons = ProblemReview.reasonCounts(store.reviewLog, cardIDs: Set(missed.map(\.id)))
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("두 번 이상 틀린 문제 \(missed.count)개").font(.callout.weight(.semibold))
                if !reasons.isEmpty {
                    Text(MistakeReason.allCases.compactMap { r in
                        reasons[r].map { "\(r.label) \($0)" }
                    }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                app.startCram(cardIDs: Interleave.order(missed, key: ProblemReview.topicKey).map(\.id),
                              title: "틀린 문제 다시 풀기")
            } label: {
                Label("다시 풀기", systemImage: "arrow.clockwise")
            }
            .disabled(missed.isEmpty)
            .help("일정과 상관없이 풀어요 (같은 유형은 연달아 내지 않아요). 틀리면 두 번 맞힐 때까지 다시 나와요.")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
    }
}

// MARK: - 상세

struct CardDetailView: View {
    let card: Card
    let onEdit: () -> Void
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @State private var confirmDelete = false
    @State private var showBack = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label(card.kindLabel, systemImage: card.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(nsColor: card.tint))
                    if let m = card.mark {
                        Text("(\(m.label))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("뒷면", isOn: $showBack)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }

                preview
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))

                if card.hasNote, let note = card.note {
                    NoteBox(title: "복습하며 남긴 설명", text: note)
                }

                if card.isLeech {
                    LeechNote(card: card, onEdit: onEdit)
                }

                stats

                actions
            }
            .padding(18)
        }
        .confirmationDialog("이 카드를 삭제할까요?", isPresented: $confirmDelete) {
            Button("삭제", role: .destructive) { app.deleteCard(card) }
        } message: {
            Text(card.kind == .cloze ? "형광펜은 그대로 두고 카드만 지워요." : "페이지에 있는 표시도 같이 지워져요.")
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let spec = card.problem {
            VStack(alignment: .leading, spacing: 10) {
                if let rect = card.rect,
                   let img = PageImageCache.shared.region(docID: card.docID, page: card.page, rect: rect) {
                    Image(nsImage: img).resizable().scaledToFit()
                }
                if showBack {
                    Divider()
                    Text("정답: \(spec.answerText)").font(.callout.weight(.semibold))
                    if let topic = spec.topic { Text("유형: \(topic)").font(.caption).foregroundStyle(.secondary) }
                    if spec.hasSolution { Text("풀이 영역 p.\((spec.solutionPage ?? 0) + 1)").font(.caption).foregroundStyle(.secondary) }
                }
            }
        } else {
            plainPreview
        }
    }

    @ViewBuilder
    private var plainPreview: some View {
        switch card.kind {
        case .question:
            VStack(alignment: .leading, spacing: 10) {
                Text(card.prompt).font(.system(size: 16, weight: .semibold, design: .serif))
                if showBack {
                    Divider()
                    if let steps = card.steps, steps.count >= 2 {
                        ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                            Text("\(i + 1). \(step)").font(.system(size: 15, design: .serif))
                        }
                    } else {
                        Text(card.answer).font(.system(size: 15, design: .serif))
                    }
                    if let rubric = card.rubric, !rubric.isEmpty {
                        Text("채점 기준").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                        ForEach(rubric, id: \.self) { Text("• \($0)").font(.callout) }
                    }
                }
            }
            .textSelection(.enabled)
        case .cloze where card.hasTextCloze:
            Text(showBack ? card.prompt : TextContext.clozeFront(card))
                .font(.system(size: 15, design: .serif))
                .lineSpacing(4)
                .textSelection(.enabled)
        default:
            if let img = PageImageCache.shared.image(for: card, masked: !showBack) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Text("원본 PDF를 찾을 수 없어요").foregroundStyle(.secondary)
            }
        }
    }

    private var stats: some View {
        let r = card.retrievability()
        return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                statLabel("상태")
                Text(card.isSuspended ? "보류" : card.srs.phase.label)
            }
            GridRow {
                statLabel("다음 복습")
                Text(card.isSuspended ? "—" : card.srs.due.formatted(date: .abbreviated, time: .shortened))
            }
            GridRow {
                statLabel("지금 기억할 확률")
                if let r {
                    HStack(spacing: 8) {
                        ProgressView(value: r).frame(width: 90)
                        Text(verbatim: "\(Int((r * 100).rounded()))%").monospacedDigit()
                    }
                } else {
                    Text("—")
                }
            }
            GridRow {
                statLabel("기억 안정도")
                Text(card.srs.stability > 0 ? String(format: "%.1f일", card.srs.stability) : "—")
                    .help("기억할 확률이 90%로 떨어지기까지 걸리는 시간")
            }
            GridRow {
                statLabel("난이도")
                Text(card.srs.difficulty > 0 ? String(format: "%.1f / 10", card.srs.difficulty) : "—")
            }
            GridRow {
                statLabel("복습 / 틀림")
                Text("\(card.srs.reps)회 / \(card.srs.lapses)회")
                    .foregroundStyle(card.isLeech ? Color.orange : Color.primary)
            }
            GridRow {
                statLabel("만든 날")
                Text(card.createdAt.formatted(date: .abbreviated, time: .omitted))
            }
        }
        .font(.callout)
        .monospacedDigit()
    }

    private func statLabel(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    app.jump(to: card)
                } label: {
                    Label("원문에서 보기", systemImage: "arrow.up.forward.square")
                }
                if card.kind != .occlusion || card.problem != nil {
                    Button {
                        onEdit()
                    } label: {
                        Label("고치기", systemImage: "pencil")
                    }
                }
            }
            HStack {
                Button {
                    store.setSuspended(card.id, !card.isSuspended)
                } label: {
                    Label(card.isSuspended ? "보류 풀기" : "보류", systemImage: card.isSuspended ? "play" : "pause")
                }
                .help("보류한 카드는 복습에 나오지 않아요")
                Button {
                    store.resetCard(card.id)
                } label: {
                    Label("처음부터", systemImage: "arrow.counterclockwise")
                }
                .help("복습 기록을 지우고 새 카드로 돌려요")
                Spacer()
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("삭제", systemImage: "trash")
                }
            }
        }
        .controlSize(.regular)
    }
}

/// 여러 번 잊은 카드에 붙는 안내 — 같은 카드를 반복하기보다 카드를 고치는 편이 낫다
struct LeechNote: View {
    let card: Card
    let onEdit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(card.srs.lapses)번이나 틀린 카드예요").font(.callout.weight(.semibold))
                Text("계속 반복하는 것보다 카드를 고치는 게 나아요. 더 잘게 나누거나, 이유나 예시를 덧붙이거나, 헷갈리는 개념이랑 비교하는 식으로 바꿔 보세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if card.kind != .occlusion || card.problem != nil {
                    Button("카드 고치기", action: onEdit)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35)))
    }
}

// MARK: - 카드 고치기

struct CardEditSheet: View {
    let card: Card
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var prompt: String
    @State private var answer: String
    @State private var note: String
    @State private var problem: ProblemDraft
    @State private var rubricText: String
    @State private var stepsText: String
    @State private var sketchText: String

    init(card: Card) {
        self.card = card
        _prompt = State(initialValue: card.prompt)
        _answer = State(initialValue: card.answer)
        _note = State(initialValue: card.note ?? "")
        _problem = State(initialValue: ProblemDraft(card: card))
        _rubricText = State(initialValue: (card.rubric ?? []).joined(separator: "\n"))
        _stepsText = State(initialValue: (card.steps ?? []).joined(separator: "\n"))
        _sketchText = State(initialValue: card.sketch ?? "")
    }

    private var steps: [String] { SequenceCheck.steps(from: stepsText) }

    private var canSave: Bool {
        switch card.variant {
        case .problem: return problem.isValid
        case .sequence: return !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && steps.count >= 2
        default:
            return !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func save() {
        switch card.variant {
        case .problem:
            guard var latest = store.card(id: card.id) else { break }
            let spec = problem.spec(keeping: latest.problem)
            latest.problem = spec
            latest.prompt = problem.trimmedTopic
            latest.answer = problem.answerText(spec)
            store.updateCard(latest)
        case .sequence:
            app.editCard(card, prompt: prompt, answer: steps.joined(separator: "\n"))
            if var latest = store.card(id: card.id) {
                latest.steps = steps
                store.updateCard(latest)
            }
        case .essay:
            app.editCard(card, prompt: prompt, answer: answer)
            if var latest = store.card(id: card.id) {
                let rubric = nonEmptyLines(rubricText)
                latest.rubric = rubric.isEmpty ? nil : rubric
                store.updateCard(latest)
            }
        default:
            app.editCard(card, prompt: prompt, answer: answer)
        }
        if SketchRegion.canSketch(card), var latest = store.card(id: card.id) {
            let guide = sketchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let value: String? = guide.isEmpty ? nil : guide
            if latest.sketch != value {
                latest.sketch = value
                store.updateCard(latest)
            }
        }
        store.setNote(card.id, note)
    }

    private var clozeOK: Bool {
        card.kind != .cloze || prompt.contains(answer.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("카드 고치기").font(.title3.bold())

            if card.problem != nil {
                ProblemEditor(draft: $problem)
                if card.problem?.hasSolution == true {
                    Button("풀이 영역 지우기") {
                        if var latest = store.card(id: card.id), var spec = latest.problem {
                            spec.solutionPage = nil
                            spec.solutionRect = nil
                            latest.problem = spec
                            store.updateCard(latest)
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            } else if card.variant == .sequence {
                field("질문") {
                    TextField("", text: $prompt).textFieldStyle(.roundedBorder)
                }
                field("단계 (맞는 순서대로 한 줄에 하나) · \(steps.count)단계") {
                    TextEditor(text: $stepsText).frame(height: 130)
                }
            } else if card.kind == .cloze {
                field("앞면에 보일 문장") {
                    TextEditor(text: $prompt).frame(height: 110)
                }
                field("가릴 부분 (위 문장에 그대로 들어 있어야 해요)") {
                    TextField("", text: $answer).textFieldStyle(.roundedBorder)
                }
                if !clozeOK {
                    Label("가릴 부분이 문장에 없어서 원문 이미지로 보여 줄게요.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } else {
                field("질문") {
                    TextField("", text: $prompt).textFieldStyle(.roundedBorder)
                }
                field(card.variant == .essay ? "모범 답안" : "답") {
                    TextEditor(text: $answer).frame(height: 110)
                }
                if card.variant == .essay {
                    field("채점 기준 (한 줄에 하나, 다른 표현은 / 로)") {
                        TextEditor(text: $rubricText).frame(height: 80)
                    }
                }
            }

            if SketchRegion.canSketch(card) {
                field("그려서 떠올리기 안내 (iPad 복습에서 그림판을 먼저 권해요)") {
                    TextField("", text: $sketchText, prompt: Text("예: 세포 소기관의 위치와 이름"))
                        .textFieldStyle(.roundedBorder)
                }
            }

            field("내 설명 (복습할 때 뒷면에 같이 보여요)") {
                TextEditor(text: $note).frame(height: 56)
            }

            Text("카드 하나에는 한 가지만 묻는 게 좋아요. 너무 길면 나눠 보세요.")
                .font(.caption)
                .foregroundStyle(.tertiary)

            HStack {
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("저장") {
                    save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSave)
            }
        }
        .padding(22)
        .frame(width: 480)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        }
    }
}
