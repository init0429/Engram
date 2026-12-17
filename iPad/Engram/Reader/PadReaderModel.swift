import EngramCore
import EngramLibrary
import EngramViews
import PDFKit
import SwiftUI

/// iPad 리더의 상태: PDF 읽고 쓰기, Apple Pencil 로 칠하기·지우기·영역 잡기, 카드 만들기, 가리기 모드.
/// 칠하는 방식과 카드는 맥과 같다 (EngramLibrary 의 PDFHighlights·PDFCards) — 어느 기기에서 만들었든 서로 알아본다.
final class PadReaderModel: ObservableObject, CardCandidateSource {
    enum Tool: String, CaseIterable, Identifiable {
        case highlight
        case eraser
        case occlusion
        case problem
        case question

        var id: String { rawValue }

        var label: String {
            switch self {
            case .highlight: return "형광펜"
            case .eraser: return "지우개"
            case .occlusion: return "가리개"
            case .problem: return "문제"
            case .question: return "질문"
            }
        }

        var symbol: String {
            switch self {
            case .highlight: return "highlighter"
            case .eraser: return "eraser"
            case .occlusion: return "rectangle.dashed"
            case .problem: return "checklist"
            case .question: return "questionmark.bubble"
            }
        }

        var hint: String {
            switch self {
            case .highlight: return "펜슬로 글자 위를 그으면 칠해져요"
            case .eraser: return "펜슬로 표시를 톡 치면 카드와 함께 지워져요"
            case .occlusion: return "펜슬로 그림의 가릴 곳을 네모로 그으면 가리개 카드가 돼요"
            case .problem: return "펜슬로 문제 전체를 네모로 그으면 정답을 적고 문제 카드가 돼요"
            case .question: return "펜슬로 질문을 붙일 곳을 톡 치세요 · 이미 있는 질문을 치면 고쳐요"
            }
        }

        /// 펜슬로 네모를 긋는 도구
        var drawsRect: Bool { self == .occlusion || self == .problem }
    }

    /// 열려 있는 문서 (동기화가 그 파일을 옮기지 않게)
    static var openDocuments: Set<UUID> = []
    /// 앱이 뒤로 갈 때 모두 저장
    static let saveAll = Notification.Name("EngramPadSaveAll")

    let docID: UUID
    let title: String
    @Published private(set) var document: PDFDocument?
    @Published private(set) var waiting = false
    @Published private(set) var failed = false
    @Published var tool: Tool = .highlight {
        didSet { if tool != .problem { solutionTarget = nil } }
    }
    @Published var mark: Mark = .key
    @Published var toast: String?
    @Published private(set) var canUndo = false
    @Published private(set) var currentPage = 0

    // 카드 만들기
    @Published var pendingQuestion: PendingQuestion?
    @Published var pendingProblem: PendingProblem?
    /// 문제 카드의 풀이 영역을 잡는 중
    @Published var solutionTarget: UUID?

    // 가리기 모드
    @Published var recallMode = false {
        didSet { applyRecall() }
    }
    @Published var recallPrompt: UUID?
    @Published private(set) var hiddenCount = 0
    private let masks = RecallMasks()
    private var recallRated: Set<UUID> = []
    private var recallClock = Date()

    // 덮고 쓰기
    @Published var covering = false
    @Published var recallCheck: RecallCheck?

    // 카드 후보 (CardCandidateSource)
    @Published var suggestions: [CardSuggestion]?
    @Published var suggestionsLoading = false
    @Published var suggestionPicks: Set<String> = []
    @Published var aiCandidates: [AssistantCandidate]?
    @Published var aiLoading = false
    @Published var aiProgress = 0.0
    @Published var aiNote: String?
    @Published var aiError: String?
    @Published var aiPicks: Set<String> = []
    @Published var showingSuggestions = false
    /// 후보 창에서 고른 쪽으로 가라고 화면에 알린다
    @Published var jump: Int?
    private var aiTask: Task<Void, Never>?

    private var url: URL?
    private var loadedDate: Date?
    private var dirty = false
    private var saveWork: DispatchWorkItem?
    private var undoStack: [(name: String, undo: () -> Void)] = []
    private var liveRect: PDFAnnotation?
    private var attempts = 0
    private var observer: NSObjectProtocol?
    private var toastToken = UUID()
    private var store: Store { Store.shared }

    init(doc: DocumentRecord) {
        docID = doc.id
        title = doc.title
        currentPage = doc.lastPage
        Self.openDocuments.insert(doc.id)
        observer = NotificationCenter.default.addObserver(forName: Self.saveAll, object: nil, queue: .main) { [weak self] _ in
            self?.save()
        }
        load()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func close() {
        cancelAssistant()
        masks.removeAll()
        save()
        Self.openDocuments.remove(docID)
        store.updateDocument(docID) { $0.lastOpened = Date() }
    }

    // MARK: 읽기

    func load() {
        guard let record = store.document(docID), let url = store.resolvedURL(for: record) else {
            // iCloud 에서 아직 목록만 받고 파일은 없을 수 있다
            retryLoad()
            return
        }
        self.url = url
        guard CloudSync.ensureDownloaded(url) else {
            retryLoad()
            return
        }
        guard let data = CloudSync.coordinatedRead(url), let doc = PDFDocument(data: data), !doc.isLocked else {
            waiting = false
            failed = true
            return
        }
        loadedDate = CloudSync.modified(url)
        waiting = false
        document = doc
        if doc.pageCount != record.pageCount {
            let n = doc.pageCount
            store.updateDocument(docID) { $0.pageCount = n }
        }
    }

    private func retryLoad() {
        attempts += 1
        guard attempts < 120 else {
            waiting = false
            failed = true
            return
        }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.load() }
    }

    var startPage: Int { store.document(docID)?.lastPage ?? 0 }

    func pageChanged(to index: Int) {
        currentPage = index
        store.updateDocument(docID) { $0.lastPage = index }
    }

    func pageIndex(_ page: PDFPage) -> Int { document?.index(for: page) ?? 0 }

    // MARK: 붙이기·떼기 (되돌리기 한 번에)

    private func insert(_ items: [PDFCards.Placed], cards: [Card], name: String) {
        for item in items { item.page.addAnnotation(item.annotation) }
        for card in cards { store.addCard(card) }
        if recallMode { masks.cover(new: items); refreshCounts() }
        push(name) { [weak self] in self?.remove(items, cards: cards, record: false) }
        markDirty()
    }

    private func remove(_ items: [PDFCards.Placed], cards: [Card], record: Bool = true, name: String = "지우기") {
        let groups = Set(items.compactMap { EngramTag($0.annotation.userName)?.id })
        for item in items { item.page.removeAnnotation(item.annotation) }
        for card in cards { store.removeCard(id: card.id) }
        masks.remove { item in item.mask.groupID.map(groups.contains) ?? false }
        refreshCounts()
        if record {
            push(name) { [weak self] in self?.insert(items, cards: cards, name: name) ; self?.dropLastUndo() }
        }
        markDirty()
    }

    private func push(_ name: String, _ undo: @escaping () -> Void) {
        undoStack.append((name, undo))
        canUndo = true
    }

    private func dropLastUndo() {
        // insert 가 되돌리기 항목을 하나 더 쌓으니 바로 뺀다 (되돌리기를 되돌리지는 않는다)
        _ = undoStack.popLast()
        canUndo = !undoStack.isEmpty
    }

    /// 방금 한 것을 되돌린다
    func undoLast() {
        guard let last = undoStack.popLast() else { return }
        last.undo()
        canUndo = !undoStack.isEmpty
        show("되돌렸어요 (\(last.name))")
    }

    // MARK: 칠하기

    /// 펜슬로 그은 곳을 칠한다. 핵심·정의 색이면 빈칸 카드도 만든다 (맥에서 칠한 것과 같다).
    func highlight(_ sel: PDFSelection) {
        guard let document, let raw = sel.string,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let gid = UUID()
        let made = PDFHighlights.annotations(for: sel, mark: mark, id: gid)
        guard let page = made.page, !made.items.isEmpty else { return }
        var cards: [Card] = []
        if mark.makesCard,
           let c = PDFCards.cloze(for: sel, on: page, rect: made.rect, mark: mark, docID: docID,
                                  pageIndex: document.index(for: page), id: gid) {
            cards = [c.card]
        }
        insert(made.items, cards: cards, name: "형광펜")
        if let card = cards.first {
            show(card.prompt.isEmpty ? "카드를 만들었어요 (문장을 못 찾아 빈칸만 있어요)" : "빈칸 카드를 만들었어요")
        }
    }

    /// 펜슬이 닿은 곳의 표시(같이 만든 줄 전체)와 그 카드를 지운다
    func erase(at point: CGPoint, on page: PDFPage) {
        guard let document else { return }
        let hit = page.annotations.last { a in
            !(a is MaskAnnotation) && EngramTag(a.userName) != nil && a.bounds.insetBy(dx: -4, dy: -4).contains(point)
        }
        guard let hit, let tag = EngramTag(hit.userName) else { return }
        let items = PDFHighlights.annotations(withID: tag.id, in: document)
        let cards = store.card(id: tag.id).map { [$0] } ?? []
        remove(items, cards: cards)
        show(cards.isEmpty ? "지웠어요" : "표시와 카드를 지웠어요")
    }

    // MARK: 영역 (가리개·문제)

    func updateLiveRect(from a: CGPoint, to b: CGPoint, on page: PDFPage) {
        if let liveRect { page.removeAnnotation(liveRect) }
        let r = PDFCards.rect(a, b)
        let ann = tool == .problem ? PDFCards.problemBox(r, solution: solutionTarget != nil) : PDFCards.occlusionBox(r)
        liveRect = ann
        page.addAnnotation(ann)
    }

    func commitRect(from a: CGPoint, to b: CGPoint, on page: PDFPage) {
        if let liveRect { page.removeAnnotation(liveRect) }
        liveRect = nil
        let r = PDFCards.rect(a, b)
        guard r.width > 6, r.height > 6 else { return }
        switch tool {
        case .occlusion:
            guard let made = PDFCards.occlusion(r, docID: docID, page: pageIndex(page)) else { return }
            insert([(made.annotation, page)], cards: [made.card], name: "가리개")
            show("가리개 카드를 만들었어요")
        case .problem:
            if let target = solutionTarget {
                solutionTarget = nil
                setSolution(of: target, page: pageIndex(page), rect: r)
                show("풀이 영역을 붙였어요")
            } else {
                pendingProblem = PendingProblem(pageIndex: pageIndex(page), rect: r)
            }
        default:
            break
        }
    }

    func createProblem(_ pending: PendingProblem, draft: ProblemDraft, pickSolution: Bool) {
        guard let page = document?.page(at: pending.pageIndex) else { return }
        let made = PDFCards.problem(pending.rect, draft: draft, docID: docID, page: pending.pageIndex)
        insert([(made.annotation, page)], cards: [made.card], name: "문제 카드")
        if pickSolution {
            solutionTarget = made.card.id
            tool = .problem
            show("이제 풀이나 해설 부분을 펜슬로 네모로 그어 주세요")
        } else {
            show("문제 카드를 만들었어요")
        }
    }

    private func setSolution(of id: UUID, page: Int, rect: CGRect?) {
        guard var card = store.card(id: id), var spec = card.problem else { return }
        let oldPage = spec.solutionPage, oldRect = spec.solutionRect
        spec.solutionPage = rect == nil ? nil : page
        spec.solutionRect = rect
        card.problem = spec
        store.updateCard(card)
        push("풀이 영역") { [weak self] in
            guard var c = self?.store.card(id: id), var s = c.problem else { return }
            s.solutionPage = oldPage
            s.solutionRect = oldRect
            c.problem = s
            self?.store.updateCard(c)
        }
    }

    // MARK: 질문

    /// 펜슬로 톡: 이미 있는 질문이면 고치고, 아니면 새로 적는다
    func tapQuestion(at p: CGPoint, on page: PDFPage) {
        if let ann = page.annotations.last(where: { a in
            EngramTag(a.userName)?.kind == .question && a.bounds.insetBy(dx: -6, dy: -6).contains(p)
        }), let tag = EngramTag(ann.userName) {
            let note = PDFCards.parseNote(ann.contents)
            let card = store.card(id: tag.id)
            pendingQuestion = PendingQuestion(pageIndex: pageIndex(page), point: p, editingID: tag.id,
                                              question: note.question, answer: note.answer,
                                              rubric: card?.rubric, steps: card?.steps)
        } else {
            pendingQuestion = PendingQuestion(pageIndex: pageIndex(page), point: p)
        }
    }

    func saveQuestion(_ question: String, answer: String, shape: QuestionShape, for pending: PendingQuestion) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let document, let page = document.page(at: pending.pageIndex) else { return }
        if let id = pending.editingID {
            // 고칠 때는 지우고 같은 ID 로 다시 만든다 (복습 기록과 일정은 카드에 남긴다)
            let old = PDFHighlights.annotations(withID: id, in: document)
            let oldCard = store.card(id: id)
            let anchor = old.first.map { CGPoint(x: $0.annotation.bounds.minX + PDFCards.chipHeight / 2,
                                                  y: $0.annotation.bounds.midY) } ?? pending.point
            for item in old { item.page.removeAnnotation(item.annotation) }
            let made = PDFCards.question(q, answer: a, at: anchor, on: page, pageIndex: pending.pageIndex,
                                         docID: docID, shape: shape, id: id)
            page.addAnnotation(made.annotation)
            if var card = made.card {
                if let oldCard { card.srs = oldCard.srs; card.createdAt = oldCard.createdAt; card.note = oldCard.note }
                if oldCard == nil { store.addCard(card) } else { store.updateCard(card) }
            } else if oldCard != nil {
                store.removeCard(id: id)
            }
            push("질문 수정") { [weak self] in
                guard let self else { return }
                page.removeAnnotation(made.annotation)
                for item in old { item.page.addAnnotation(item.annotation) }
                if let oldCard { self.store.addCard(oldCard) } else { self.store.removeCard(id: id) }
                self.markDirty()
            }
            markDirty()
            show("질문을 고쳤어요")
            return
        }
        let made = PDFCards.question(q, answer: a, at: pending.point, on: page, pageIndex: pending.pageIndex,
                                     docID: docID, shape: shape)
        insert([(made.annotation, page)], cards: made.card.map { [$0] } ?? [], name: shape.actionName)
        show(made.card == nil ? "메모를 붙였어요 (답을 적으면 카드가 돼요)" : "\(shape.actionName)를 만들었어요")
    }

    func deleteQuestion(_ pending: PendingQuestion) {
        guard let id = pending.editingID, let document else { return }
        let items = PDFHighlights.annotations(withID: id, in: document)
        remove(items, cards: store.card(id: id).map { [$0] } ?? [], name: "질문 지우기")
    }

    // MARK: 가리기 모드

    private func applyRecall() {
        masks.removeAll()
        recallPrompt = nil
        if recallMode, let document {
            masks.cover(document)
            recallRated = []
            recallClock = Date()
        }
        refreshCounts()
    }

    private func refreshCounts() {
        hiddenCount = masks.hiddenCount
    }

    /// 손가락으로 가림막을 톡: 숨김 ↔ 확인. 카드가 있는 곳을 열면 떠올렸는지 묻는다.
    @discardableResult
    func toggleMask(at p: CGPoint, on page: PDFPage) -> Bool {
        guard recallMode, let (gid, revealed) = masks.toggle(at: p, on: page) else { return false }
        refreshCounts()
        if revealed, let gid, StudySettings.shared.recallFeedback, !recallRated.contains(gid),
           let card = store.card(id: gid), !card.isSuspended {
            recallPrompt = gid
        } else if !revealed, recallPrompt == gid {
            recallPrompt = nil
        }
        return true
    }

    func hideAll() {
        recallPrompt = nil
        masks.hideAll()
        refreshCounts()
    }

    /// 떠올렸는지 — 복습 한 번으로 친다 (일정·기록에 들어감)
    func rateRecall(_ rating: Rating) {
        guard let id = recallPrompt else { return }
        recallPrompt = nil
        let now = Date()
        let seconds = min(60, max(0, now.timeIntervalSince(recallClock)))
        recallClock = now
        guard let record = store.recordRecall(cardID: id, rating: rating, seconds: seconds, at: now) else { return }
        recallRated.insert(id)
        push("떠올리기 기록") { [weak self] in
            self?.store.undoRecall(record)
            self?.recallRated.remove(id)
        }
        if record.scheduled {
            show(rating == .again ? "다시 볼 카드로 넣었어요"
                 : "다음 복습: \(Scheduler.label(from: now, to: record.after.srs.due)) 뒤")
        }
    }

    // MARK: 덮고 쓰기

    var currentSummary: String { store.document(docID)?.pageSummaries[currentPage] ?? "" }

    /// 덮고 쓴 글을 저장하고, 이 쪽에서 칠한 것과 비교하게 한다
    func finishCover(summary: String, check: Bool) {
        covering = false
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = currentPage
        if !text.isEmpty { store.updateDocument(docID) { $0.pageSummaries[page] = text } }
        guard check else { return }
        if let c = store.recallCheck(docID: docID, page: page) {
            recallCheck = c
        } else {
            show("이 쪽에는 비교할 카드가 없어요")
        }
    }

    func finishRecallCheck(_ check: RecallCheck, remembered: Set<UUID>) {
        let missed = store.finishRecallCheck(check, remembered: remembered)
        show(missed.isEmpty ? "칠한 것을 모두 떠올렸어요" : "놓친 \(missed.count)개는 복습에서 먼저 나와요")
    }

    // MARK: 카드 후보

    func openSuggestions() {
        loadSuggestions()
        showingSuggestions = true
    }

    private func loadSuggestions() {
        guard suggestions == nil, !suggestionsLoading, let document, let url else { return }
        save()   // 파일에서 따로 읽으니 화면과 같게
        suggestionsLoading = true
        let expected = document.pageCount
        let existing = Set(store.cards(docID: docID).map(\.answer))
        Task { @MainActor [weak self] in
            let found = await CandidateFinder.rules(url: url, expectedPages: expected, skip: [], existing: existing)
            self?.suggestionsLoading = false
            self?.suggestions = found ?? []
        }
    }

    @discardableResult
    func addSuggestedCards(_ picks: [CardSuggestion]) -> Int {
        guard let document else { return 0 }
        let (items, cards) = PDFCards.suggested(picks, in: document, docID: docID)
        let made = Set(picks.map(\.id))
        suggestions?.removeAll { made.contains($0.id) }
        suggestionPicks.subtract(made)
        guard !cards.isEmpty else { return 0 }
        insert(items, cards: cards, name: "카드 후보")
        show("카드 \(cards.count)장을 만들었어요")
        return cards.count
    }

    @discardableResult
    func addAssistantCards(_ picks: [AssistantCandidate]) -> Int {
        guard let document else { return 0 }
        let (items, cards) = PDFCards.assistant(picks, in: document, docID: docID)
        let made = Set(picks.map(\.id))
        aiCandidates?.removeAll { made.contains($0.id) }
        aiPicks.subtract(made)
        guard !cards.isEmpty else { return 0 }
        insert(items, cards: cards, name: "AI 후보")
        show("카드 \(cards.count)장을 만들었어요")
        return cards.count
    }

    func findWithAssistant() {
        guard !aiLoading, let document, let url else { return }
        let study = StudySettings.shared
        if let blocker = study.claudeBlocker {
            aiError = blocker
            return
        }
        save()
        aiLoading = true
        aiProgress = 0
        aiError = nil
        aiNote = nil
        let expected = document.pageCount
        let existing = Set(store.cards(docID: docID).map(\.answer))
        let assistant = study.assistant()
        let model = study.claudeModel
        let ruleTerms = Set((suggestions ?? []).map(\.term))
        aiTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let (found, note) = try await CandidateFinder.assistant(
                    url: url, expectedPages: expected, skip: [], existing: existing, ruleTerms: ruleTerms,
                    using: assistant, model: model) { p in
                    Task { @MainActor [weak self] in self?.aiProgress = p }
                }
                self.aiCandidates = found
                self.aiNote = note
            } catch is CancellationError {
            } catch {
                self.aiError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self.aiLoading = false
        }
    }

    func cancelAssistant() {
        aiTask?.cancel()
        aiTask = nil
        aiLoading = false
    }

    func assistantEstimate() -> AssistantCost.Estimate? {
        guard let document else { return nil }
        return CandidateFinder.estimate(document, skip: [], model: StudySettings.shared.claudeModel)
    }

    func show(page: Int) {
        showingSuggestions = false
        jump = page
    }

    // MARK: 도구

    func toggleTool() {
        tool = tool == .eraser ? .highlight : .eraser
        show(tool.label)
    }

    func show(_ text: String) {
        toast = text
        let token = UUID()
        toastToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.toast = nil
        }
    }

    // MARK: 저장

    private func markDirty() {
        dirty = true
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        // 큰 PDF 는 저장에 몇 초 걸려서, 지난번에 오래 걸렸으면 덜 자주 저장한다 (닫거나 앱을 내릴 때는 바로 저장)
        DispatchQueue.main.asyncAfter(deadline: .now() + AutosaveDelay.next(base: 3, lastWrite: lastWriteSeconds),
                                      execute: work)
    }

    /// 지난번 PDF 저장에 걸린 시간
    private var lastWriteSeconds: TimeInterval?

    func save() {
        saveWork?.cancel()
        guard dirty, let document, let url else { return }
        // 화면 전용 가림막은 떼고 저장한 뒤 다시 붙인다
        let transient = masks.items
        for t in transient { t.page.removeAnnotation(t.mask) }
        if let liveRect, let page = liveRect.page { page.removeAnnotation(liveRect) }
        let started = Date()
        let data = document.dataRepresentation()
        lastWriteSeconds = Date().timeIntervalSince(started)
        for t in transient { t.page.addAnnotation(t.mask) }
        guard let data else { return }
        // 연 뒤에 다른 기기에서 바뀌었으면 그 판은 백업해 두고 이 기기 것을 쓴다 (나중에 고친 쪽)
        if let loadedDate, let current = CloudSync.modified(url), current.timeIntervalSince(loadedDate) > 1 {
            backup(url)
        }
        if CloudSync.coordinatedWrite(data, to: url) {
            dirty = false
            loadedDate = CloudSync.modified(url)
            CloudSync.shared.syncSoon()
        } else {
            show("저장하지 못했어요")
        }
    }

    private func backup(_ url: URL) {
        let dir = Store.shared.directory.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let dest = dir.appendingPathComponent("\(safe) (다른 기기, \(Int(Date().timeIntervalSince1970))).pdf")
        _ = CloudSync.coordinatedCopy(from: url, to: dest, date: nil)
    }
}
