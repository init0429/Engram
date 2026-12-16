import AppKit
import Combine
import CoreImage
import PDFKit
import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case select, highlight, pen, eraser, occlusion, question, problem

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: return "선택"
        case .highlight: return "형광펜"
        case .pen: return "펜"
        case .eraser: return "지우개"
        case .occlusion: return "가리개"
        case .question: return "질문"
        case .problem: return "문제"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .highlight: return "highlighter"
        case .pen: return "pencil.tip"
        case .eraser: return "eraser"
        case .occlusion: return "rectangle.dashed"
        case .question: return "questionmark.bubble"
        case .problem: return "pencil.and.list.clipboard"
        }
    }

    var key: String {
        switch self {
        case .select: return "V"
        case .highlight: return "H"
        case .pen: return "P"
        case .eraser: return "E"
        case .occlusion: return "O"
        case .question: return "Q"
        case .problem: return "X"
        }
    }

    var help: String {
        switch self {
        case .select: return "텍스트 선택, 스크롤"
        case .highlight: return "핵심이나 정의 색으로 칠하면 빈칸 카드가 돼요"
        case .pen: return "자유롭게 필기해요"
        case .eraser: return "필기, 형광펜, 카드를 지워요. 실수했으면 ⌘Z"
        case .occlusion: return "그림이나 수식을 드래그해서 가리면 카드가 돼요"
        case .question: return "궁금한 걸 적어 두세요. 답까지 쓰면 카드가 돼요. 서술형·순서 카드도 여기서 만들어요"
        case .problem: return "기출 문제를 드래그해서 잡으면 문제 카드가 돼요. 틀린 문제는 잊을 때쯤 다시 풀어요"
        }
    }

    /// 한/영 입력 상태와 무관하게 동작하도록 문자 대신 키 코드로 매핑
    static func from(keyCode: UInt16) -> Tool? {
        switch keyCode {
        case 9: return .select      // V
        case 4: return .highlight   // H
        case 35: return .pen        // P
        case 14: return .eraser     // E
        case 31: return .occlusion  // O
        case 12: return .question   // Q
        case 7: return .problem     // X
        default: return nil
        }
    }
}

struct PendingQuestion: Identifiable {
    let id = UUID()
    let pageIndex: Int
    let point: CGPoint
    /// 기존 질문을 고치는 중이면 그 ID
    var editingID: UUID? = nil
    var question: String = ""
    var answer: String = ""
    /// 서술형 카드의 채점 기준, 순서 카드의 단계 (고칠 때)
    var rubric: [String]? = nil
    var steps: [String]? = nil
}

/// 문제 영역을 잡고 정답을 적는 중
struct PendingProblem: Identifiable {
    let id = UUID()
    let pageIndex: Int
    let rect: CGRect
}

/// PDF 목차 한 줄. 페이지는 객체로 들고 있어 필기 페이지를 끼워도 어긋나지 않는다.
struct OutlineNode: Identifiable {
    let id = UUID()
    let title: String
    let page: PDFPage?
    var children: [OutlineNode]?
}

struct IndexItem: Identifiable {
    let id: UUID
    let page: Int
    var text: String
    let rect: CGRect
}

/// 초 단위로 바뀌는 값은 따로 둬서 리더 전체가 매초 다시 그려지지 않게 한다.
final class ReadingClock: ObservableObject {
    @Published var pageSeconds: [Int: Double]
    @Published var now = Date()
    @Published var focusEnd: Date?
    /// 집중 뒤 쉬는 시간이 끝나는 때
    @Published var breakEnd: Date?
    var focusStart: Date?
    /// 마지막으로 고른 집중 시간(분) — 쉬는 시간 길이와 다시 시작할 때 쓴다
    var focusMinutes = 25

    init(pageSeconds: [Int: Double]) {
        self.pageSeconds = pageSeconds
    }
}

final class ReaderController: NSObject, ObservableObject {
    typealias Placed = (annotation: PDFAnnotation, page: PDFPage)

    struct RecallPrompt: Equatable {
        let cardID: UUID
    }

    enum CoachNote: Equatable {
        /// 빈칸이 너무 길다 (최소 정보 원칙)
        case longCloze
        /// 페이지의 n% 넘게 칠했다
        case dense(Int)
        /// 글자가 없는 페이지에서 칠하려 했다
        case noText
        /// 가리기 모드 결과를 일정에 넣었다 (다음 복습까지, nil 이면 곧 다시)
        case recallSaved(String?)
        /// 고른 카드 후보로 카드를 만들었다
        case suggestionsAdded(Int)
    }

    struct RecallCheck: Identifiable {
        let id = UUID()
        let page: Int
        let summary: String
        let cards: [Card]
    }

    enum PretestOffer: Equatable {
        /// 이 문서에 복습할 카드가 있다
        case due(Int)
        /// 복습할 건 없지만 지난번에 본 카드로 몸풀기
        case warmup([UUID])
    }

    let docID: UUID
    let url: URL
    let title: String
    let document: PDFDocument
    let pdfView = StudyPDFView()
    let clock: ReadingClock
    /// 튜토리얼 연습 문서면 읽은 시간을 공부 기록에 넣지 않는다
    let isPractice: Bool

    @Published var tool: Tool = .select {
        didSet {
            if tool != .highlight, tool != .select { pdfView.clearSelection() }
            focusPDF()
        }
    }
    @Published var mark: Mark = .key
    @Published var recallMode = false {
        didSet {
            guard recallMode != oldValue else { return }
            if recallMode {
                recallRated = []
                recallClock = Date()
            } else {
                recallPrompt = nil
            }
            applyRecall()
        }
    }
    @Published var nightMode = false {
        didSet { applyNight() }
    }
    /// 두 쪽씩 보기 (모든 문서에 공통으로 기억)
    @Published var twoUp = UserDefaults.standard.bool(forKey: "reader.twoUp") {
        didSet {
            UserDefaults.standard.set(twoUp, forKey: "reader.twoUp")
            pdfView.displayMode = twoUp ? .twoUpContinuous : .singlePageContinuous
        }
    }
    @Published var currentPage = 0
    @Published var pendingQuestion: PendingQuestion?
    /// 문제 카드: 정답을 적을 영역
    @Published var pendingProblem: PendingProblem?
    /// 문제 카드의 풀이 영역을 잡는 중이면 그 카드 (다음에 드래그한 곳이 풀이가 된다)
    @Published var solutionTarget: UUID?
    @Published var sessionEnded = false
    @Published var revision = 0
    @Published var confusions: [IndexItem] = []
    @Published var notes: [IndexItem] = []
    @Published var searchText = ""
    @Published var searchStatus: String?
    @Published var saveError: String?
    /// 가져온 문서의 원본 파일이 그 뒤로 바뀌었는지
    @Published var sourceChanged = false

    // 떠올리기를 돕는 것들
    /// 가리기 모드에서 방금 연 곳 — 떠올렸는지 물어본다
    @Published var recallPrompt: RecallPrompt?
    /// 화면 아래에 잠깐 뜨는 안내 (긴 빈칸, 너무 많이 칠함 등)
    @Published var coach: CoachNote?
    /// '내 말로 한 줄'을 쓰는 동안 페이지를 덮는다
    @Published var covering = false
    /// 다 쓰고 나서 칠한 것과 비교하기
    @Published var recallCheck: RecallCheck?
    /// 오랜만에 열었을 때 "읽기 전에 먼저 떠올려 볼까요?"
    @Published var pretest: PretestOffer?
    /// 쉬는 시간이 끝났다
    @Published var breakOver = false
    /// 지금 페이지에 글자가 없는지 (스캔본)
    @Published var pageWithoutText = false
    /// 이 문서에서 찾은 용어·정의 카드 후보 (nil = 아직 안 찾음)
    @Published var suggestions: [CardSuggestion]?
    @Published var suggestionsLoading = false
    /// 문서를 처음 열었을 때 위쪽에 "후보 N개" 를 한 번 알린다
    @Published var suggestionBanner = false
    @Published var showingSuggestions = false
    /// 후보 창에서 고른 것 (창을 닫았다 열어도 남는다)
    @Published var suggestionPicks: Set<String> = []
    /// AI 도우미가 낸 후보 (nil = 아직 안 찾음)
    @Published var aiCandidates: [AssistantCandidate]?
    @Published var aiLoading = false
    @Published var aiProgress = 0.0
    /// 찾기를 마친 뒤 알릴 말 (어디서 찾았는지, 쓴 비용, 규칙으로 돌아간 까닭)
    @Published var aiNote: String?
    @Published var aiError: String?
    @Published var aiPicks: Set<String> = []
    private var aiTask: Task<Void, Never>?

    private var recallRated: Set<UUID> = []
    private var recallClock = Date()
    private var coachToken = UUID()
    private var denseWarned: Set<Int> = []
    private var longClozeWarned = 0
    private var coverPage = 0
    private var ocrSources: [PDFDocument] = []
    private var ocrRunning = false
    /// 글자 인식을 그만하라고 했는지 (읽은 데까지만 반영한다)
    var ocrCancelled = false

    private var searchResults: [PDFSelection] = []
    private var searchIndex = 0
    private var lastQuery = ""

    private var masks: [(mask: MaskAnnotation, page: PDFPage)] = []
    private var flashes: [(mask: MaskAnnotation, page: PDFPage)] = []
    private var liveInk: PDFAnnotation?
    private var liveRect: PDFAnnotation?

    private var dirty = false
    var hasUnsavedChanges: Bool { dirty }
    private var saveWork: DispatchWorkItem?
    private var ticker: Timer?
    private var lastActivity = Date()
    private var eventMonitor: Any?
    private var tickCount = 0
    private var pendingStudy: Double = 0
    private var restored = false
    private let initialPage: Int

    private var store: Store { Store.shared }
    /// 화면에 떠 있을 때만 되돌리기를 기록한다. 창이 떨어진 뒤에도 기록을 지울 수 있게 기억해 둔다.
    private weak var knownUndo: UndoManager?
    private var undo: UndoManager? {
        let u = pdfView.window?.undoManager
        if let u { knownUndo = u }
        return u
    }

    init?(record: DocumentRecord, url: URL) {
        guard let doc = PDFDocument(url: url), !doc.isLocked else { return nil }
        self.docID = record.id
        self.url = url
        self.title = record.title
        self.isPractice = record.practice
        self.document = doc
        self.clock = ReadingClock(pageSeconds: record.pageSeconds)
        let start = min(max(record.lastPage, 0), max(doc.pageCount - 1, 0))
        self.initialPage = start
        self._currentPage = Published(initialValue: start)
        super.init()

        pdfView.document = doc
        pdfView.autoScales = true
        pdfView.displayMode = UserDefaults.standard.bool(forKey: "reader.twoUp") ? .twoUpContinuous : .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = NSColor.underPageBackgroundColor
        pdfView.controller = self

        NotificationCenter.default.addObserver(
            self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: pdfView)

        if doc.pageCount != record.pageCount {
            let id = record.id, n = doc.pageCount
            DispatchQueue.main.async { Store.shared.updateDocument(id) { $0.pageCount = n } }
        }
        refreshIndex()
        syncChips()
        checkPageText()
        pretest = Self.pretestOffer(for: record)
    }

    /// 오랜만에 연 문서면 다시 읽기 전에 먼저 떠올려 보게 한다 (사전 질문 효과)
    private static func pretestOffer(for record: DocumentRecord) -> PretestOffer? {
        guard !record.practice, let last = record.lastOpened, Date().timeIntervalSince(last) > 6 * 3600 else { return nil }
        let store = Store.shared
        let due = store.dueCount(docID: record.id)
        if due > 0 { return .due(due) }
        let seen = store.cards(docID: record.id)
            .filter { !$0.isSuspended && $0.srs.phase != .new && $0.page <= record.lastPage }
            .sorted { $0.page > $1.page }
        guard seen.count >= 3 else { return nil }
        return .warmup(seen.prefix(15).map(\.id))
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        ticker?.invalidate()
        if let m = eventMonitor { NSEvent.removeMonitor(m) }
    }

    var pageCount: Int { document.pageCount }

    /// PDF 에 들어 있는 목차 (없으면 빈 배열)
    lazy var outline: [OutlineNode] = Self.buildOutline(document)

    private static func buildOutline(_ doc: PDFDocument) -> [OutlineNode] {
        guard let root = doc.outlineRoot else { return [] }
        func walk(_ node: PDFOutline, depth: Int) -> [OutlineNode] {
            guard depth < 8 else { return [] }
            var out: [OutlineNode] = []
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                let kids = walk(child, depth: depth + 1)
                out.append(OutlineNode(title: child.label ?? "—", page: child.destination?.page,
                                       children: kids.isEmpty ? nil : kids))
            }
            return out
        }
        return walk(root, depth: 0)
    }

    func go(to page: PDFPage) {
        pdfView.go(to: page)
        focusPDF()
    }

    // MARK: - 생명주기

    func activate() {
        if eventMonitor == nil {
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .scrollWheel, .mouseMoved]) { [weak self] event in
                guard let self else { return event }
                self.lastActivity = Date()
                if event.type == .keyDown, self.handleKey(event) { return nil }
                return event
            }
        }
        if ticker == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                self?.tick()
            }
            RunLoop.main.add(t, forMode: .common)
            ticker = t
        }
        if let record = store.document(docID), record.isImported {
            sourceChanged = store.sourceChanged(record)
        }
        if !restored {
            restored = true
            let target = initialPage
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, let page = self.document.page(at: target) else { return }
                self.pdfView.go(to: page)
                self.focusPDF()
            }
            // 처음 여는 문서면 용어·정의 후보를 찾아 한 번 알려 준다 (카드는 고른 것만 만든다)
            if !isPractice, store.document(docID)?.suggestionsSeen != true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.loadSuggestions(announce: true)
                }
            }
        } else {
            focusPDF()
        }
    }

    func deactivate() {
        // 창 하나의 되돌리기 기록을 모든 문서가 같이 쓰므로, 다른 문서로 넘어가면 이 문서 몫은 지운다
        (pdfView.window?.undoManager ?? knownUndo)?.removeAllActions(withTarget: self)
        if let m = eventMonitor { NSEvent.removeMonitor(m) }
        eventMonitor = nil
        ticker?.invalidate()
        ticker = nil
        covering = false
        flush()
    }

    func flush() {
        flushReadingTime()
        saveWork?.cancel()
        writePDF()
    }

    private func focusPDF() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.pdfView.window else { return }
            self.knownUndo = w.undoManager
            if !(w.firstResponder is NSText) { w.makeFirstResponder(self.pdfView) }
        }
    }

    @objc private func pageChanged() {
        guard let p = pdfView.currentPage else { return }
        let i = document.index(for: p)
        guard i != currentPage else { return }
        currentPage = i
        // 덮어 둔 채 다른 페이지로 가면 덮개를 걷는다 (비교는 하지 않음)
        if covering && i != coverPage { covering = false }
        // 읽기 시작했으면 "먼저 떠올려 볼까요?"는 거둔다
        if pretest != nil && abs(i - initialPage) >= 2 { pretest = nil }
        checkPageText()
    }

    // MARK: - 키보드

    private func handleKey(_ event: NSEvent) -> Bool {
        guard !ocrRunning, let window = pdfView.window, window.isKeyWindow, event.window === window,
              window.attachedSheet == nil else { return false }
        if window.firstResponder is NSText { return false }   // 검색창·요약 입력 중
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command) || mods.contains(.control) || mods.contains(.option) { return false }

        // 키를 누르고 있을 때 R 이 계속 켜졌다 꺼지는 것 방지 (알아듣는 키면 삼키기만)
        let known: Set<UInt16> = [9, 4, 35, 14, 31, 12, 18, 19, 20, 21, 22, 23, 15, 33, 30, 46]
        if event.isARepeat { return known.contains(event.keyCode) }

        if let t = Tool.from(keyCode: event.keyCode) {
            tool = t
            return true
        }
        if tool == .pen, handlePenKey(event.keyCode) { return true }
        let markKeys: [UInt16: Mark] = [18: .key, 19: .definition, 20: .example, 21: .confusion]
        if let m = markKeys[event.keyCode] {
            mark = m
            if tool == .select || tool == .eraser { tool = .highlight }
            return true
        }
        switch event.keyCode {
        case 15:                                            // R · ⇧R
            if mods.contains(.shift) { hideAll() } else { recallMode.toggle() }
            return true
        case 53:                                            // Esc
            // 문제 카드의 풀이 영역을 잡던 중이면 그것만 그만둔다
            if solutionTarget != nil {
                solutionTarget = nil
                return true
            }
            // 할 일이 없을 땐 삼키지 않는다 (전체 화면 나가기 같은 시스템 동작을 막지 않게)
            guard tool != .select || pdfView.currentSelection != nil else { return false }
            tool = .select
            pdfView.clearSelection()
            return true
        default: return false
        }
    }

    /// 펜 도구일 때: 1–6 색, [ ] 굵기, M 마커
    private func handlePenKey(_ code: UInt16) -> Bool {
        let pen = PenSettings.shared
        let colorKeys: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5]
        if let i = colorKeys[code] {
            pen.colorIndex = i
            objectWillChange.send()
            return true
        }
        switch code {
        case 33: pen.step(width: -1)            // [
        case 30: pen.step(width: 1)             // ]
        case 46: pen.marker.toggle()            // M
        default: return false
        }
        objectWillChange.send()
        return true
    }

    // MARK: - 시간 측정 (메타인지)

    private func tick() {
        let now = Date()
        clock.now = now
        let engaged = NSApp.isActive
            && pdfView.window?.isKeyWindow == true
            && now.timeIntervalSince(lastActivity) < 120
        if engaged {
            clock.pageSeconds[currentPage, default: 0] += 1
            if !isPractice { pendingStudy += 1 }
        }
        if let end = clock.focusEnd, now >= end {
            clock.focusEnd = nil
            NSSound(named: NSSound.Name("Glass"))?.play()
            sessionEnded = true
        }
        if let end = clock.breakEnd, now >= end {
            clock.breakEnd = nil
            NSSound(named: NSSound.Name("Glass"))?.play()
            breakOver = true
        }
        tickCount += 1
        if tickCount % 20 == 0 { flushReadingTime() }
    }

    private func flushReadingTime() {
        if pendingStudy > 0 {
            store.addStudyTime(pendingStudy)
            pendingStudy = 0
        }
        let seconds = clock.pageSeconds
        let page = currentPage
        store.updateDocument(docID) {
            $0.pageSeconds = seconds
            $0.lastPage = page
            $0.lastOpened = Date()
        }
    }

    // MARK: - 집중 세션

    func startFocus(minutes: Int) {
        clock.breakEnd = nil
        clock.focusMinutes = minutes
        clock.focusStart = Date()
        clock.focusEnd = Date().addingTimeInterval(TimeInterval(minutes * 60))
    }

    func stopFocus() {
        clock.focusEnd = nil
    }

    /// 집중한 시간의 4분의 1만큼 쉰다. 24분 공부·6분 휴식처럼 정해 두고 쉬면
    /// 내키는 대로 쉴 때보다 덜 지치고 집중이 잘 된다 (Biwer 외, 2023).
    var breakMinutes: Int { max(3, Int((Double(clock.focusMinutes) / 4).rounded())) }

    func startBreak() {
        clock.focusEnd = nil
        clock.breakEnd = Date().addingTimeInterval(TimeInterval(breakMinutes * 60))
    }

    func stopBreak() {
        clock.breakEnd = nil
    }

    /// 세션 동안 만든 카드 — 세션 직후 바로 인출 연습(시험 효과)
    var sessionCards: [Card] {
        guard let start = clock.focusStart else { return [] }
        return store.cards(docID: docID).filter { $0.createdAt >= start }
    }

    // MARK: - 주석 삽입/삭제 (되돌리기 지원)

    private func insert(_ items: [Placed], card: Card?, action: String) {
        insert(items, cards: card.map { [$0] } ?? [], action: action)
    }

    private func remove(_ items: [Placed], card: Card?, action: String) {
        remove(items, cards: card.map { [$0] } ?? [], action: action)
    }

    private func insert(_ items: [Placed], cards: [Card], action: String) {
        for it in items { it.page.addAnnotation(it.annotation) }
        for card in cards { store.addCard(card) }
        maskNew(items)
        markDirty(reindex: items.contains { EngramTag($0.annotation.userName) != nil })
        undo?.registerUndo(withTarget: self) { target in
            target.remove(items, cards: cards, action: action)
        }
        undo?.setActionName(action)
    }

    private func remove(_ items: [Placed], cards: [Card], action: String) {
        var groups = Set<UUID>()
        for it in items {
            it.page.removeAnnotation(it.annotation)
            if let tag = EngramTag(it.annotation.userName) { groups.insert(tag.id) }
        }
        for card in cards { store.removeCard(id: card.id) }
        if !groups.isEmpty {
            removeMasks { m in
                guard let g = m.groupID else { return false }
                return groups.contains(g)
            }
        }
        markDirty(reindex: !groups.isEmpty)
        undo?.registerUndo(withTarget: self) { target in
            target.insert(items, cards: cards, action: action)
        }
        undo?.setActionName(action)
    }

    private func markDirty(reindex: Bool = true) {
        dirty = true
        revision += 1
        notePageCache.removeAll()
        if reindex {
            refreshIndex()
            syncChips()
        }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writePDF() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private func pageIndex(_ page: PDFPage) -> Int { document.index(for: page) }

    func annotations(withID id: UUID) -> [Placed] {
        var out: [Placed] = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for a in page.annotations where !(a is MaskAnnotation) {
                if EngramTag(a.userName)?.id == id { out.append((a, page)) }
            }
        }
        return out
    }

    // MARK: - 형광펜

    func highlightSelection() {
        guard tool == .highlight, let sel = pdfView.currentSelection, let raw = sel.string else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let gid = UUID()
        let (items, firstPage, firstRect) = highlightAnnotations(for: sel, mark: mark, id: gid)
        pdfView.clearSelection()
        guard let page = firstPage, !items.isEmpty else { return }

        var card: Card?
        var cued = false
        if mark.makesCard {
            let answer = TextContext.normalize(text)
            let pageText = page.string ?? ""
            var range = NSRange(location: NSNotFound, length: 0)
            for i in 0..<sel.numberOfTextRanges(on: page) {
                let r = sel.range(at: i, on: page)
                guard r.location != NSNotFound, r.length > 0 else { continue }
                range = range.location == NSNotFound ? r : NSUnionRange(range, r)
            }
            let sentence = TextContext.sentence(around: range, in: pageText)
                ?? TextContext.sentence(containing: answer, in: pageText)
            // 표나 "키워드: 설명"처럼 마침표로 끝나지 않는 글은 문장을 찾을 수 없다.
            // 그럴 땐 같은 줄의 양옆 글자(키워드)를 단서로 삼는다: 설명을 통째로 칠하고 키워드만 보고 떠올리기.
            let bounded = sentence.map { s in s.last.map { ".!?。！？".contains($0) } ?? false } ?? false
            var context = sentence ?? ""
            if !bounded, let row = rowContext(for: answer, rect: firstRect, on: page) {
                context = row
                cued = true
            }
            card = Card(id: gid, docID: docID, page: pageIndex(page), kind: .cloze, mark: mark,
                        prompt: context, answer: answer, rect: firstRect)
        }
        insert(items, card: card, action: "형광펜")
        Tutorial.shared.complete(.highlight)

        // 문장을 통째로 빈칸으로 만들면 떠올리기 어려운 카드가 된다 (한 카드에 하나만).
        // 키워드를 단서로 설명을 떠올리는 카드는 길어도 괜찮다.
        if let card, (card.prompt.isEmpty && card.answer.count > 15)
            || (!cued && card.answer.count >= 40) || card.answer.count >= 90 {
            if longClozeWarned < 2 {
                longClozeWarned += 1
                showCoach(.longCloze)
            }
        } else if !cued {
            // 키워드를 단서로 설명을 통째로 칠하는 공부법이면 많이 칠하는 게 정상이다
            checkDensity(on: page)
        }
    }

    /// 선택 영역을 줄마다 형광펜 주석으로 만든다 (iPad 와 같은 방식)
    private func highlightAnnotations(for sel: PDFSelection, mark: Mark, id gid: UUID)
        -> (items: [Placed], page: PDFPage?, rect: CGRect) {
        PDFHighlights.annotations(for: sel, mark: mark, id: gid)
    }

    // MARK: - 카드 후보

    /// 뒤에서 용어·정의 후보를 찾는다. announce 면 다 찾은 뒤 위쪽에 한 번 알린다.
    func loadSuggestions(announce: Bool = false) {
        guard suggestions == nil, !suggestionsLoading else { return }
        // 파일에서 따로 읽으므로 화면과 파일이 같아야 한다 (필기 페이지를 넣었으면 저장부터)
        flush()
        suggestionsLoading = true
        let url = self.url
        let expected = document.pageCount
        let skip = Set((0..<expected).filter { isNotePage($0) })
        let existing = Set(store.cards(docID: docID).map(\.answer))
        Task { @MainActor [weak self] in
            let found = await Task.detached(priority: .utility) {
                SuggestionExtractor.run(url: url, expectedPages: expected, skip: skip, existing: existing)
            }.value
            guard let self else { return }
            self.suggestionsLoading = false
            self.suggestions = found ?? []
            if announce, let found, !found.isEmpty, self.store.document(self.docID)?.suggestionsSeen != true {
                self.suggestionBanner = true
            }
        }
    }

    /// 후보 창을 연다 (아직 안 찾았으면 찾기 시작)
    func openSuggestions() {
        dismissSuggestionBanner()
        loadSuggestions()
        showingSuggestions = true
    }

    func dismissSuggestionBanner() {
        suggestionBanner = false
        if store.document(docID)?.suggestionsSeen != true {
            store.updateDocument(docID) { $0.suggestionsSeen = true }
        }
    }

    /// 고른 후보를 직접 칠한 것과 똑같이 만든다: PDF 형광펜 + 빈칸 카드. 한 번에 되돌릴 수 있다.
    @discardableResult
    func addSuggestedCards(_ picks: [CardSuggestion]) -> Int {
        var items: [Placed] = []
        var cards: [Card] = []
        for s in picks {
            guard let sel = locate(s) else { continue }
            let gid = UUID()
            let made = highlightAnnotations(for: sel, mark: s.mark, id: gid)
            guard let page = made.page, !made.items.isEmpty else { continue }
            items += made.items
            cards.append(Card(id: gid, docID: docID, page: pageIndex(page), kind: .cloze, mark: s.mark,
                              prompt: s.sentence, answer: s.term, rect: made.rect))
        }
        let made = Set(picks.map(\.id))
        suggestions?.removeAll { made.contains($0.id) }
        suggestionPicks.subtract(made)
        guard !cards.isEmpty else { return 0 }
        insert(items, cards: cards, action: "카드 후보")
        showCoach(.suggestionsAdded(cards.count), force: true)
        return cards.count
    }

    // MARK: - AI 후보

    /// AI 도우미로 후보를 찾는다. Claude 는 설정에서 키·나이·동의를 마쳤을 때만 쓰고, 아니면 기기 안 AI → 규칙.
    func findWithAssistant() {
        guard !aiLoading else { return }
        flush()
        let study = StudySettings.shared
        if let blocker = study.claudeBlocker {
            aiError = blocker
            return
        }
        aiLoading = true
        aiProgress = 0
        aiError = nil
        aiNote = nil
        let url = self.url
        let expected = document.pageCount
        let skip = Set((0..<expected).filter { isNotePage($0) })
        let existing = Set(store.cards(docID: docID).map(\.answer))
        let assistant = study.assistant()
        let model = study.claudeModel
        let ruleTerms = Set((suggestions ?? []).map(\.term))
        aiTask = Task { @MainActor [weak self] in
            let pages = await Task.detached(priority: .utility) {
                SuggestionExtractor.pages(url: url, expectedPages: expected, skip: skip)
            }.value
            guard let self else { return }
            guard let pages, !pages.isEmpty else {
                self.aiLoading = false
                self.aiError = pages == nil ? "문서를 다시 읽지 못했어요. 저장한 뒤 다시 해 주세요." : "글자가 있는 쪽이 없어요."
                return
            }
            do {
                let run = try await AssistantRouter.suggest(using: assistant, pages: pages, existing: existing) { p in
                    Task { @MainActor [weak self] in self?.aiProgress = p }
                }
                var found = run.value
                if run.source == .rules {
                    // 규칙으로 돌아왔으면 '규칙' 탭에 이미 있는 것은 빼고 보여 준다
                    found.removeAll { ruleTerms.contains($0.term) }
                }
                self.aiCandidates = found
                self.aiNote = Self.assistantNote(run, model: model)
            } catch is CancellationError {
            } catch {
                self.aiError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self.aiLoading = false
        }
    }

    /// Claude 로 보내기 전에 보여 줄 비용 어림. 앞쪽 몇 쪽의 글자 수로 문서 전체를 어림한다.
    func assistantEstimate() -> AssistantCost.Estimate? {
        let indices = (0..<document.pageCount).filter { !isNotePage($0) }
        guard !indices.isEmpty else { return nil }
        let sample = indices.prefix(12).compactMap { document.page(at: $0)?.string }
        guard !sample.isEmpty else { return nil }
        let pages = indices.enumerated().map { i, page in
            TermSuggester.PageText(page: page, text: sample[i % sample.count])
        }
        return AssistantCost.estimate(pages, model: StudySettings.shared.claudeModel)
    }

    func cancelAssistant() {
        aiTask?.cancel()
        aiTask = nil
        aiLoading = false
    }

    static func assistantNote(_ run: AssistantRun<[AssistantCandidate]>, model: AssistantModel) -> String {
        var parts: [String] = []
        if let reason = run.fallback {
            parts.append("\(reason.errorDescription ?? "AI를 쓸 수 없어요.") 그래서 규칙으로 찾았어요.")
        } else {
            parts.append("\(run.source.label)\(run.source == .claude ? " \(model.label)" : "")로 찾았어요.")
        }
        if run.skipped > 0 { parts.append("\(run.skipped)묶음은 모델이 답하지 않아 건너뛰었어요.") }
        if let usage = run.usage, run.source == .claude {
            parts.append("쓴 비용 약 \(AssistantCost.label(usage.dollars(model))) (입력 \(usage.inputTokens)·출력 \(usage.outputTokens)토큰).")
        }
        return parts.joined(separator: " ")
    }

    /// 고른 AI 후보로 카드를 만든다. 빈칸은 직접 칠한 것처럼 형광펜과 빈칸 카드, 응용 질문은 근거 문장 옆 질문 칩. 한 번에 되돌린다.
    @discardableResult
    func addAssistantCards(_ picks: [AssistantCandidate]) -> Int {
        var items: [Placed] = []
        var cards: [Card] = []
        for c in picks {
            switch c.kind {
            case .cloze:
                guard let s = c.suggestion, let sel = locate(s) else { continue }
                let gid = UUID()
                let made = highlightAnnotations(for: sel, mark: s.mark, id: gid)
                guard let page = made.page, !made.items.isEmpty else { continue }
                items += made.items
                cards.append(Card(id: gid, docID: docID, page: pageIndex(page), kind: .cloze, mark: s.mark,
                                  prompt: s.sentence, answer: s.term, rect: made.rect))
            case .question:
                guard let page = document.page(at: c.page) else { continue }
                // 근거 문장 오른쪽 위에 붙인다 (못 찾으면 쪽 위 여백)
                let box = page.bounds(for: .mediaBox)
                var anchor = CGPoint(x: box.maxX - 40, y: box.maxY - 40)
                if let text = page.string,
                   let r = TermSuggester.locate(term: c.quote, sentence: c.quote, in: text, anywhere: true),
                   let bounds = page.selection(for: r)?.bounds(for: page), !bounds.isNull {
                    anchor = CGPoint(x: bounds.maxX + 6, y: bounds.maxY)
                }
                let gid = UUID()
                let r = chipRect(question: c.question, anchor: anchor, on: page)
                let ann = PDFAnnotation(bounds: r, forType: .text, withProperties: nil)
                ann.contents = Self.noteContents(c.question, c.answer)
                ann.color = QuestionChip.cardTint
                ann.iconType = .help
                ann.userName = EngramTag(kind: .question, mark: nil, id: gid).string
                items.append((ann, page))
                cards.append(Card(id: gid, docID: docID, page: c.page, kind: .question, mark: nil,
                                  prompt: c.question, answer: c.answer, rect: r))
            }
        }
        let made = Set(picks.map(\.id))
        aiCandidates?.removeAll { made.contains($0.id) }
        aiPicks.subtract(made)
        guard !cards.isEmpty else { return 0 }
        insert(items, cards: cards, action: "AI 후보")
        showCoach(.suggestionsAdded(cards.count), force: true)
        return cards.count
    }

    /// 후보 낱말이 PDF 어디에 있는지. 찾은 페이지를 먼저 보고, 페이지가 밀렸으면 문서 전체에서 같은 문장을 찾는다.
    private func locate(_ s: CardSuggestion) -> PDFSelection? {
        func find(on index: Int, anywhere: Bool) -> PDFSelection? {
            guard let page = document.page(at: index), let text = page.string, !text.isEmpty,
                  let r = TermSuggester.locate(term: s.term, sentence: s.sentence, in: text, anywhere: anywhere)
            else { return nil }
            return page.selection(for: r)
        }
        if s.page < document.pageCount, let sel = find(on: s.page, anywhere: false) { return sel }
        for i in 0..<document.pageCount where i != s.page {
            if let sel = find(on: i, anywhere: false) { return sel }
        }
        return s.page < document.pageCount ? find(on: s.page, anywhere: true) : nil
    }

    /// 칠한 곳과 같은 줄(여러 줄이면 그 높이 전체)에서 왼쪽·오른쪽에 있는 글자를 단서로 붙인 문맥.
    /// 표의 한 행이나 "키워드: 설명" 줄에서 설명만 칠했을 때 키워드가 앞면에 남는다.
    private func rowContext(for answer: String, rect: CGRect, on page: PDFPage) -> String? {
        guard !rect.isNull, rect.height > 1 else { return nil }
        let box = page.bounds(for: .mediaBox)
        let band = rect.insetBy(dx: 0, dy: min(1, rect.height * 0.1))
        func text(_ r: CGRect) -> String {
            guard r.width > 2 else { return "" }
            return TextContext.normalize(page.selection(for: r)?.string ?? "")
        }
        var left = text(CGRect(x: box.minX, y: band.minY, width: rect.minX - 2 - box.minX, height: band.height))
        var right = text(CGRect(x: rect.maxX + 2, y: band.minY, width: box.maxX - rect.maxX - 2, height: band.height))
        if left.count > 160 { left = "…" + String(left.suffix(160)) }
        if right.count > 160 { right = String(right.prefix(160)) + "…" }
        guard left.count + right.count >= 2 else { return nil }
        return [left, answer, right].filter { !$0.isEmpty }.joined(separator: "   ")
    }

    /// 한 페이지에서 칠한 비율. 다 칠하면 정작 중요한 게 안 보인다.
    private func checkDensity(on page: PDFPage) {
        let index = pageIndex(page)
        guard !denseWarned.contains(index) else { return }
        let total = (page.string ?? "").reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
        guard total >= 300 else { return }
        var marked = 0
        for a in page.annotations where a.type == "Highlight" && EngramTag(a.userName) != nil {
            let s = page.selection(for: a.bounds)?.string ?? ""
            marked += s.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
        }
        let ratio = Double(marked) / Double(total)
        guard ratio > 0.3 else { return }
        denseWarned.insert(index)
        showCoach(.dense(min(100, Int((ratio * 100).rounded()))))
    }

    // MARK: - 안내

    /// force: 설정에서 도움말을 꺼도 보여 줄 것 (오류 안내, 기록 확인)
    func showCoach(_ note: CoachNote, force: Bool = false) {
        guard force || StudySettings.shared.coaching else { return }
        // 공부 방법 코치는 익숙해지면 줄인다 (전문성 역전 효과)
        switch note {
        case .longCloze, .dense:
            let level = StudySettings.shared.guidanceLevel(reviews: Store.shared.reviewLog.count)
            guard force || Guidance.showsStrategyCoach(level) else { return }
        default:
            break
        }
        coach = note
        let token = UUID()
        coachToken = token
        let seconds: Double
        if case .recallSaved = note { seconds = 2.5 } else { seconds = 9 }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.coachToken == token else { return }
            self.coach = nil
        }
    }

    // MARK: - 펜

    private func makeInk(_ pts: [CGPoint]) -> PDFAnnotation? {
        guard let first = pts.first else { return nil }
        let pen = PenSettings.shared
        let width = pen.strokeWidth
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in pts {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -width * 2, dy: -width * 2)
        let o = bounds.origin
        func local(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x - o.x, y: p.y - o.y) }

        let path = NSBezierPath()
        path.move(to: local(first))
        if pts.count == 1 {
            path.line(to: NSPoint(x: local(first).x + 0.2, y: local(first).y))
        } else {
            // 중점을 잇는 곡선으로 손떨림을 부드럽게
            for i in 1..<pts.count {
                let prev = pts[i - 1], cur = pts[i]
                let mid = CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2)
                path.curve(to: local(mid), controlPoint1: local(prev), controlPoint2: local(prev))
            }
            path.line(to: local(pts[pts.count - 1]))
        }
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        let a = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        a.color = pen.strokeColor
        let border = PDFBorder()
        border.lineWidth = width
        a.border = border
        a.add(path)
        return a
    }

    func updateLiveInk(_ pts: [CGPoint], on page: PDFPage) {
        if let l = liveInk { page.removeAnnotation(l) }
        liveInk = makeInk(pts)
        if let l = liveInk { page.addAnnotation(l) }
    }

    func commitInk(_ pts: [CGPoint], on page: PDFPage) {
        if let l = liveInk { page.removeAnnotation(l) }
        liveInk = nil
        guard let a = makeInk(pts) else { return }
        insert([(a, page)], card: nil, action: "펜")
        Tutorial.shared.complete(.pen)
    }

    // MARK: - 지우개

    func erase(at p: CGPoint, on page: PDFPage) {
        guard let hit = hitAnnotation(at: p, on: page) else { return }
        if let tag = EngramTag(hit.userName) {
            let group = annotations(withID: tag.id)
            remove(group.isEmpty ? [(hit, page)] : group, card: store.card(id: tag.id), action: "지우기")
        } else {
            remove([(hit, page)], card: nil, action: "지우기")
        }
    }

    private func hitAnnotation(at p: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        for a in page.annotations.reversed() {
            if a is MaskAnnotation || a is QuestionChip { continue }
            switch a.type ?? "" {
            case "Ink":
                guard a.bounds.insetBy(dx: -4, dy: -4).contains(p) else { continue }
                let local = CGPoint(x: p.x - a.bounds.minX, y: p.y - a.bounds.minY)
                for path in a.paths ?? [] {
                    let stroked = path.cgPath.copy(
                        strokingWithWidth: max(path.lineWidth, 2) + 8,
                        lineCap: .round, lineJoin: .round, miterLimit: 10)
                    if stroked.contains(local) { return a }
                }
            case "Highlight", "Underline", "StrikeOut", "Square", "Circle", "Text", "FreeText":
                if a.bounds.insetBy(dx: -2, dy: -2).contains(p) { return a }
            default:
                continue
            }
        }
        return nil
    }

    // MARK: - 가리개 (이미지 가림 카드)

    private func makeOcclusion(_ r: CGRect) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: r, forType: .square, withProperties: nil)
        a.color = Theme.occlusion
        a.interiorColor = Theme.occlusion.withAlphaComponent(0.12)
        let border = PDFBorder()
        border.lineWidth = 1.2
        a.border = border
        return a
    }

    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func updateLiveRect(from a: CGPoint, to b: CGPoint, on page: PDFPage, problem: Bool = false) {
        if let l = liveRect { page.removeAnnotation(l) }
        let ann = problem ? makeProblemBox(rect(a, b), solution: solutionTarget != nil) : makeOcclusion(rect(a, b))
        liveRect = ann
        page.addAnnotation(ann)
    }

    func commitOcclusion(from a: CGPoint, to b: CGPoint, on page: PDFPage) {
        if let l = liveRect { page.removeAnnotation(l) }
        liveRect = nil
        let r = rect(a, b)
        guard r.width > 6, r.height > 6 else { return }
        let gid = UUID()
        let ann = makeOcclusion(r)
        ann.userName = EngramTag(kind: .occlusion, mark: nil, id: gid).string
        let card = Card(id: gid, docID: docID, page: pageIndex(page), kind: .occlusion,
                        mark: nil, prompt: "", answer: "", rect: r)
        insert([(ann, page)], card: card, action: "가리개")
        Tutorial.shared.complete(.occlusion)
    }

    // MARK: - 문제 카드

    /// 문제 영역 표시: 청록색 점선 테두리 (풀이 영역을 잡을 때는 초록)
    private func makeProblemBox(_ r: CGRect, solution: Bool = false) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: r, forType: .square, withProperties: nil)
        let tint = solution ? NSColor.systemGreen : NSColor.systemTeal
        a.color = tint
        a.interiorColor = tint.withAlphaComponent(0.06)
        let border = PDFBorder()
        border.lineWidth = 1.4
        border.style = .dashed
        border.dashPattern = [5, 3]
        a.border = border
        return a
    }

    /// 드래그를 마쳤다: 풀이 영역을 잡는 중이면 그 카드에 붙이고, 아니면 정답을 물어본다
    func commitProblem(from a: CGPoint, to b: CGPoint, on page: PDFPage) {
        if let l = liveRect { page.removeAnnotation(l) }
        liveRect = nil
        let r = rect(a, b)
        guard r.width > 6, r.height > 6 else { return }
        if let target = solutionTarget {
            solutionTarget = nil
            setSolution(of: target, page: pageIndex(page), rect: r)
            return
        }
        pendingProblem = PendingProblem(pageIndex: pageIndex(page), rect: r)
    }

    func createProblem(_ pending: PendingProblem, draft: ProblemDraft, pickSolution: Bool) {
        guard let page = document.page(at: pending.pageIndex) else { return }
        let gid = UUID()
        let ann = makeProblemBox(pending.rect)
        ann.userName = EngramTag(kind: .problem, mark: nil, id: gid).string
        let spec = draft.spec(keeping: nil)
        let card = Card(id: gid, docID: docID, page: pending.pageIndex, kind: .occlusion, mark: nil,
                        prompt: draft.trimmedTopic, answer: draft.answerText(spec), rect: pending.rect,
                        problem: spec)
        insert([(ann, page)], card: card, action: "문제 카드")
        if pickSolution {
            solutionTarget = gid
            tool = .problem
        }
    }

    /// 풀이 영역을 잡는다 (되돌리기 가능)
    func setSolution(of id: UUID, page: Int, rect: CGRect?) {
        guard var card = store.card(id: id), var spec = card.problem else { return }
        let oldPage = spec.solutionPage, oldRect = spec.solutionRect
        spec.solutionPage = rect == nil ? nil : page
        spec.solutionRect = rect
        card.problem = spec
        store.updateCard(card)
        undo?.registerUndo(withTarget: self) { target in
            target.setSolution(of: id, page: oldPage ?? 0, rect: oldRect)
        }
        undo?.setActionName("풀이 영역")
    }

    // MARK: - 질문 (정교화 질문)

    private var chips: [(chip: QuestionChip, page: PDFPage)] = []

    func requestQuestion(at p: CGPoint, on page: PDFPage) {
        pendingQuestion = PendingQuestion(pageIndex: pageIndex(page), point: p)
    }

    static func parseNote(_ contents: String?) -> (question: String, answer: String) {
        let s = contents ?? ""
        if s.hasPrefix("Q. "), let r = s.range(of: "\nA. ") {
            return (String(s[s.index(s.startIndex, offsetBy: 3)..<r.lowerBound]), String(s[r.upperBound...]))
        }
        return (s, "")
    }

    private static func noteContents(_ q: String, _ a: String) -> String {
        a.isEmpty ? q : "Q. \(q)\nA. \(a)"
    }

    /// 칩 크기에 맞춘 사각형 — 누른 점이 배지 중앙에 오도록, 페이지 밖으로 나가지 않게
    private func chipRect(question: String, anchor p: CGPoint, on page: PDFPage) -> CGRect {
        let size = QuestionChip.size(for: question)
        let h = QuestionChip.height
        let r = CGRect(x: p.x - h / 2, y: p.y - h / 2, width: size.width, height: size.height)
        return clamp(r, to: page)
    }

    private func clamp(_ r: CGRect, to page: PDFPage) -> CGRect {
        let box = page.bounds(for: .mediaBox)
        var o = r.origin
        o.x = min(max(o.x, box.minX + 2), box.maxX - r.width - 2)
        o.y = min(max(o.y, box.minY + 2), box.maxY - r.height - 2)
        return CGRect(origin: o, size: r.size)
    }

    func addQuestion(_ question: String, answer: String, at pending: PendingQuestion,
                     shape: QuestionShape = .plain) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let id = pending.editingID {
            updateQuestion(id: id, question: q, answer: a, shape: shape)
            return
        }
        guard let page = document.page(at: pending.pageIndex) else { return }

        let gid = UUID()
        let r = chipRect(question: q, anchor: pending.point, on: page)
        let ann = PDFAnnotation(bounds: r, forType: .text, withProperties: nil)
        ann.contents = Self.noteContents(q, a)
        ann.color = a.isEmpty ? QuestionChip.noteTint : QuestionChip.cardTint
        ann.iconType = a.isEmpty ? .note : .help
        ann.userName = EngramTag(kind: .question, mark: nil, id: gid).string

        var card: Card?
        if !a.isEmpty {
            card = Card(id: gid, docID: docID, page: pending.pageIndex, kind: .question,
                        mark: nil, prompt: q, answer: a, rect: r)
            shape.apply(to: &card!)
        }
        insert([(ann, page)], card: card, action: shape.actionName)
        Tutorial.shared.complete(.question)
    }

    /// 질문·답 고치기 — 답을 새로 적으면 카드가 생기고, 지우면 메모로 돌아간다 (복습 기록은 유지)
    /// shape 가 nil 이면 서술형 기준·순서 단계는 그대로 둔다
    private func updateQuestion(id: UUID, question q: String, answer a: String, shape: QuestionShape? = nil) {
        guard let placed = annotations(withID: id).first else { return }
        let ann = placed.annotation
        let old = Self.parseNote(ann.contents)
        let oldCard = store.card(id: id)

        ann.contents = Self.noteContents(q, a)
        ann.color = a.isEmpty ? QuestionChip.noteTint : QuestionChip.cardTint
        ann.iconType = a.isEmpty ? .note : .help
        let size = QuestionChip.size(for: q)
        ann.bounds = clamp(CGRect(origin: ann.bounds.origin, size: size), to: placed.page)

        if a.isEmpty {
            if oldCard != nil { store.removeCard(id: id) }
        } else if var card = oldCard {
            card.prompt = q
            card.answer = a
            card.rect = ann.bounds
            shape?.apply(to: &card)
            store.updateCard(card)
        } else {
            var card = Card(id: id, docID: docID, page: pageIndex(placed.page), kind: .question,
                            mark: nil, prompt: q, answer: a, rect: ann.bounds)
            shape?.apply(to: &card)
            store.addCard(card)
        }
        markDirty()

        undo?.registerUndo(withTarget: self) { target in
            target.updateQuestion(id: id, question: old.question, answer: old.answer)
            if let oldCard { target.store.addCard(oldCard) }
        }
        undo?.setActionName("질문 수정")
    }

    /// 카드 보관함·복습 화면에서 질문 카드를 고칠 때
    func setQuestionText(id: UUID, question: String, answer: String) {
        updateQuestion(id: id, question: question, answer: answer)
    }

    func deleteQuestion(id: UUID) {
        let items = annotations(withID: id)
        guard !items.isEmpty else { return }
        remove(items, card: store.card(id: id), action: "질문 삭제")
    }

    /// 칩을 누르면 내용을 고칠 수 있는 시트를 연다
    func editQuestion(_ chip: QuestionChip, on page: PDFPage) {
        guard let id = chip.groupID else { return }
        let note = Self.parseNote(chip.source?.contents)
        let card = store.card(id: id)
        pendingQuestion = PendingQuestion(pageIndex: pageIndex(page), point: chip.bounds.origin,
                                          editingID: id, question: note.question, answer: note.answer,
                                          rubric: card?.rubric, steps: card?.steps)
    }

    func chip(at p: CGPoint, on page: PDFPage) -> QuestionChip? {
        chips.last { $0.page == page && $0.chip.bounds.insetBy(dx: -2, dy: -2).contains(p) }?.chip
    }

    /// 끄는 동안 미리보기
    func previewChip(_ chip: QuestionChip, origin: CGPoint, on page: PDFPage) {
        chip.lifted = true
        chip.bounds = clamp(CGRect(origin: origin, size: chip.bounds.size), to: page)
        page.removeAnnotation(chip)
        page.addAnnotation(chip)
    }

    func commitChipMove(_ chip: QuestionChip) {
        chip.lifted = false
        guard let id = chip.groupID else { return }
        moveQuestion(id: id, to: chip.bounds)
    }

    func cancelChipLift(_ chip: QuestionChip, on page: PDFPage) {
        chip.lifted = false
        page.removeAnnotation(chip)
        page.addAnnotation(chip)
    }

    private func moveQuestion(id: UUID, to rect: CGRect) {
        guard let placed = annotations(withID: id).first else { return }
        let old = placed.annotation.bounds
        guard old != rect else { syncChips(); return }
        placed.annotation.bounds = rect
        if var card = store.card(id: id) {
            card.rect = rect
            store.updateCard(card)
        }
        markDirty()
        undo?.registerUndo(withTarget: self) { target in
            target.moveQuestion(id: id, to: old)
        }
        undo?.setActionName("질문 이동")
    }

    /// 파일 속 메모 주석은 숨기고 칩으로 다시 그린다
    private func syncChips() {
        for c in chips { c.page.removeAnnotation(c.chip) }
        chips = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for a in page.annotations {
                guard !(a is QuestionChip), let tag = EngramTag(a.userName), tag.kind == .question else { continue }
                let note = Self.parseNote(a.contents)
                let size = QuestionChip.size(for: note.question)
                if a.bounds.size != size {
                    // 예전 아이콘 크기(20×20)로 저장된 메모는 칩 크기로 맞춘다
                    a.bounds = clamp(CGRect(origin: a.bounds.origin, size: size), to: page)
                }
                a.shouldDisplay = false
                let chip = QuestionChip(bounds: a.bounds, forType: .square, withProperties: nil)
                chip.groupID = tag.id
                chip.source = a
                chip.question = note.question
                chip.hasAnswer = !note.answer.isEmpty
                chips.append((chip, page))
            }
        }
        for c in chips { c.page.addAnnotation(c.chip) }
    }

    // MARK: - 카드 관리

    func deleteCard(_ card: Card) {
        // 빈칸 카드는 형광펜은 남기고 카드만, 가리개·질문은 표식까지 지운다
        let items = card.kind == .cloze ? [] : annotations(withID: card.id)
        remove(items, card: card, action: "카드 삭제")
    }

    /// 헷갈린 곳을 내 말로 설명해 보는 질문 카드 (자기 설명)
    func explain(_ item: IndexItem) {
        let text = TextContext.normalize(item.text)
        let snippet = text.count > 40 ? String(text.prefix(40)) + "…" : text
        let question = snippet.isEmpty ? "여기가 무슨 뜻인지 내 말로 설명해 보기" : "‘\(snippet)’ 내 말로 설명해 보기"
        go(toPage: item.page, rect: item.rect)
        pendingQuestion = PendingQuestion(pageIndex: item.page,
                                          point: CGPoint(x: item.rect.maxX + 4, y: item.rect.midY),
                                          question: question)
    }

    // MARK: - 덮고 떠올려 쓰기
    //
    // 페이지를 보면서 정리하면 아는 느낌만 생긴다. 처음 쓸 때는 페이지를 덮고,
    // 다 쓰면 이 페이지에서 칠한 것과 비교해서 놓친 걸 바로 풀게 한다.

    func beginCover() {
        guard StudySettings.shared.coverWhileSummarizing, !covering else { return }
        let existing = store.document(docID)?.pageSummaries[currentPage] ?? ""
        guard existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        coverPage = currentPage
        covering = true
    }

    /// check: 다 썼으니 칠한 것과 비교하기 / false: 그냥 덮개만 걷기
    func endCover(check: Bool) {
        guard covering else { return }
        covering = false
        guard check else { return }
        let summary = store.document(docID)?.pageSummaries[coverPage] ?? ""
        let cards = store.cards(docID: docID).filter { $0.page == coverPage && $0.kind != .occlusion && !$0.isSuspended }
        guard !cards.isEmpty else { return }
        recallCheck = RecallCheck(page: coverPage, summary: summary, cards: cards)
    }

    /// 비교한 결과를 공부 기록에 남긴다 (복습 일정은 그대로). 놓친 카드를 돌려준다.
    func finishRecallCheck(_ check: RecallCheck, remembered: Set<UUID>) -> [UUID] {
        let now = Date()
        for card in check.cards {
            store.logReview(card, rating: remembered.contains(card.id) ? .good : .again, seconds: 0, kind: .coverWrite, at: now)
        }
        return check.cards.map(\.id).filter { !remembered.contains($0) }
    }

    // MARK: - 가리기 모드 (능동 회상)
    //
    // 가림막은 "숨김 ↔ 확인" 두 상태를 오간다. 확인한 곳을 다시 누르면 다시 가려지고,
    // ⇧R 로 모두 한 번에 다시 가릴 수 있다. 가리기 모드에서 새로 칠한 형광펜·가리개는 바로 가려진다.

    private func makeMask(for a: PDFAnnotation) -> MaskAnnotation? {
        // 질문 표시와 문제 영역은 덮지 않는다 (가리기 모드는 칠한 곳·가리개만)
        guard !(a is MaskAnnotation), let tag = EngramTag(a.userName), tag.kind != .question,
              tag.kind != .problem else { return nil }
        let m = MaskAnnotation(bounds: a.bounds, forType: .square, withProperties: nil)
        m.groupID = tag.id
        m.color = tag.mark?.solidColor ?? Theme.occlusion
        return m
    }

    private func applyRecall() {
        removeMasks { _ in true }
        guard recallMode else { return }
        var toAdd: [(mask: MaskAnnotation, page: PDFPage)] = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for a in page.annotations {
                if let m = makeMask(for: a) { toAdd.append((m, page)) }
            }
        }
        for item in toAdd { item.page.addAnnotation(item.mask) }
        masks = toAdd
        objectWillChange.send()
    }

    /// 가리기 모드 중 새로 생긴 형광펜·가리개를 즉시 가린다
    private func maskNew(_ items: [Placed]) {
        guard recallMode else { return }
        var added: [(mask: MaskAnnotation, page: PDFPage)] = []
        for it in items {
            if let m = makeMask(for: it.annotation) {
                it.page.addAnnotation(m)
                added.append((m, it.page))
            }
        }
        masks += added
        if let first = added.first { flash(first.mask.bounds, on: first.page) }
        objectWillChange.send()
    }

    private func removeMasks(where shouldRemove: (MaskAnnotation) -> Bool) {
        masks.removeAll { item in
            guard shouldRemove(item.mask) else { return false }
            item.page.removeAnnotation(item.mask)
            return true
        }
    }

    /// 속성만 바뀐 가림막은 다시 붙여야 화면이 갱신된다
    private func redraw(_ item: (mask: MaskAnnotation, page: PDFPage)) {
        item.page.removeAnnotation(item.mask)
        item.page.addAnnotation(item.mask)
    }

    /// 누른 위치의 가림막 묶음(같은 형광펜의 여러 줄)을 숨김 ↔ 확인으로 뒤집는다
    func toggleMask(at p: CGPoint, on page: PDFPage) -> Bool {
        guard let hit = masks.last(where: { $0.page == page && $0.mask.bounds.insetBy(dx: -2, dy: -1).contains(p) }) else {
            return false
        }
        let gid = hit.mask.groupID
        let reveal = !hit.mask.revealed
        for item in masks where item.mask.groupID == gid {
            item.mask.revealed = reveal
            redraw(item)
        }
        objectWillChange.send()
        if reveal {
            Tutorial.shared.complete(.recall)
            if let gid, canAskRecall(gid) { recallPrompt = RecallPrompt(cardID: gid) }
        } else if let gid, recallPrompt?.cardID == gid {
            recallPrompt = nil
        }
        return true
    }

    /// 확인했던 곳을 전부 다시 가린다 (⇧R)
    func hideAll() {
        guard recallMode else {
            recallMode = true
            return
        }
        recallPrompt = nil
        for item in masks where item.mask.revealed {
            item.mask.revealed = false
            redraw(item)
        }
        objectWillChange.send()
    }

    /// 카드가 있는 곳이고, 이번 가리기에서 아직 안 골랐으면 떠올렸는지 묻는다
    private func canAskRecall(_ id: UUID) -> Bool {
        guard StudySettings.shared.recallFeedback, !recallRated.contains(id),
              let card = store.card(id: id), !card.isSuspended else { return false }
        return true
    }

    /// 가리기 모드에서 떠올렸는지 — 복습 한 번으로 친다 (일정·기록에 들어감). ⌘Z 로 되돌릴 수 있다.
    func rateRecall(_ rating: Rating) {
        guard let prompt = recallPrompt, let before = store.card(id: prompt.cardID) else {
            recallPrompt = nil
            return
        }
        let now = Date()
        let seconds = min(60, max(0, now.timeIntervalSince(recallClock)))
        recallClock = now
        recallPrompt = nil
        recallRated.insert(before.id)

        var card = before
        let wasNew = card.srs.phase == .new
        let schedule = !isPractice
        if schedule {
            card.srs = Scheduler.next(card, rating, now: now)
            store.updateCard(card)
            if wasNew { store.logNewIntroduced(docID: docID, at: now) }
        }
        let event = store.logReview(before, rating: rating, seconds: seconds, kind: schedule ? .cover : .cram, at: now)
        undo?.registerUndo(withTarget: self) { target in
            target.store.undoReview(event, restoring: before, newIntroduced: wasNew && schedule)
            target.recallRated.remove(before.id)
        }
        undo?.setActionName("떠올리기 기록")
        if schedule {
            let next: String? = rating == .again ? nil : Scheduler.label(from: now, to: card.srs.due)
            showCoach(.recallSaved(next), force: true)
        }
    }

    func skipRecallPrompt() {
        recallPrompt = nil
    }

    var hiddenCount: Int {
        Set(masks.filter { !$0.mask.revealed }.compactMap { $0.mask.groupID }).count
    }

    var revealedCount: Int {
        Set(masks.filter { $0.mask.revealed }.compactMap { $0.mask.groupID }).count
    }

    // MARK: - 필기 페이지

    private var noteSources: [PDFDocument] = []
    private var notePageCache: [ObjectIdentifier: Bool] = [:]

    func isNotePage(_ index: Int) -> Bool {
        guard let page = document.page(at: index) else { return false }
        let key = ObjectIdentifier(page)
        if let v = notePageCache[key] { return v }
        let v = page.string?.contains(NotePaper.marker) ?? false
        notePageCache[key] = v
        return v
    }

    /// 현재 페이지 바로 뒤에 같은 크기의 필기 페이지를 끼워 넣는다
    func insertNotePage(_ style: NotePaper.Style) {
        guard !ocrRunning, let ref = document.page(at: currentPage) else { return }
        let size = ref.bounds(for: .mediaBox).size
        guard let made = NotePaper.page(size: size, style: style) else { return }
        noteSources.append(made.0)
        let index = currentPage + 1
        performInsertPage(made.1, at: index, cards: [], summary: nil, action: "필기 페이지 추가")
        DispatchQueue.main.async { [weak self] in
            self?.pdfView.go(to: made.1)
            if self?.tool == .select { self?.tool = .pen }
        }
    }

    func deleteCurrentNotePage() {
        guard !ocrRunning, isNotePage(currentPage) else { return }
        performRemovePage(at: currentPage, action: "필기 페이지 삭제")
    }

    private static func shiftKeys<V>(_ dict: [Int: V], from index: Int, by delta: Int) -> [Int: V] {
        var out: [Int: V] = [:]
        for (k, v) in dict { out[k >= index ? k + delta : k] = v }
        return out
    }

    private func performInsertPage(_ page: PDFPage, at index: Int, cards: [Card], summary: String?, action: String) {
        document.insert(page, at: index)
        clock.pageSeconds = Self.shiftKeys(clock.pageSeconds, from: index, by: 1)
        store.shiftPages(docID: docID, from: index, by: 1)
        for c in cards { store.addCard(c) }
        if let summary { store.updateDocument(docID) { $0.pageSummaries[index] = summary } }
        pdfView.layoutDocumentView()
        flushReadingTime()
        markDirty()
        undo?.registerUndo(withTarget: self) { target in
            target.performRemovePage(at: index, action: action)
        }
        undo?.setActionName(action)
    }

    private func performRemovePage(at index: Int, action: String) {
        guard let page = document.page(at: index) else { return }
        store.removeBookmark(docID: docID, page: index)
        let cards = store.cards(docID: docID).filter { $0.page == index }
        let summary = store.document(docID)?.pageSummaries[index]
        for c in cards { store.removeCard(id: c.id) }
        store.updateDocument(docID) { $0.pageSummaries[index] = nil }

        for item in masks where item.page == page { page.removeAnnotation(item.mask) }
        masks.removeAll { $0.page == page }

        document.removePage(at: index)
        var secs = clock.pageSeconds
        secs[index] = nil
        clock.pageSeconds = Self.shiftKeys(secs, from: index + 1, by: -1)
        store.shiftPages(docID: docID, from: index + 1, by: -1)
        pdfView.layoutDocumentView()
        if currentPage >= document.pageCount { currentPage = max(document.pageCount - 1, 0) }
        flushReadingTime()
        markDirty()
        undo?.registerUndo(withTarget: self) { target in
            target.performInsertPage(page, at: index, cards: cards, summary: summary, action: action)
        }
        undo?.setActionName(action)
    }

    // MARK: - 이동 / 맥락 복원

    func go(toPage index: Int, rect: CGRect? = nil) {
        guard let page = document.page(at: index) else { return }
        if let r = rect {
            pdfView.go(to: r.insetBy(dx: -40, dy: -120), on: page)
            flash(r, on: page)
        } else {
            pdfView.go(to: page)
        }
        focusPDF()
    }

    private func flash(_ r: CGRect, on page: PDFPage) {
        let m = MaskAnnotation(bounds: r, forType: .square, withProperties: nil)
        m.style = .flash
        page.addAnnotation(m)
        flashes.append((m, page))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            page.removeAnnotation(m)
            self?.flashes.removeAll { $0.mask === m }
        }
    }

    // MARK: - 책갈피

    var isBookmarked: Bool {
        store.document(docID)?.bookmarks?.contains(currentPage) ?? false
    }

    func toggleBookmark() {
        store.toggleBookmark(docID: docID, page: currentPage)
        objectWillChange.send()
    }

    /// 전체 검색에서 고른 결과로 이동해 그 낱말을 선택해 보여 준다
    func reveal(query: String, onPage index: Int) {
        guard let page = document.page(at: index) else { return }
        let matches = document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
            .filter { $0.pages.contains(page) }
        if let first = matches.first {
            pdfView.go(to: first)
            pdfView.setCurrentSelection(first, animate: true)
        } else {
            pdfView.go(to: page)
        }
        focusPDF()
    }

    // MARK: - 검색

    func runSearch() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { clearSearch(); return }
        if q != lastQuery {
            lastQuery = q
            searchResults = document.findString(q, withOptions: [.caseInsensitive, .diacriticInsensitive])
            searchIndex = 0
            for s in searchResults { s.color = NSColor.systemOrange.withAlphaComponent(0.6) }
            pdfView.highlightedSelections = searchResults
        } else if !searchResults.isEmpty {
            searchIndex = (searchIndex + 1) % searchResults.count
        }
        guard !searchResults.isEmpty else {
            searchStatus = "결과 없음"
            return
        }
        let sel = searchResults[searchIndex]
        pdfView.go(to: sel)
        pdfView.setCurrentSelection(sel, animate: true)
        searchStatus = "\(searchIndex + 1) / \(searchResults.count)"
    }

    func clearSearch() {
        searchResults = []
        lastQuery = ""
        searchStatus = nil
        pdfView.highlightedSelections = nil
    }

    // MARK: - 야간 읽기

    private func applyNight() {
        pdfView.wantsLayer = true
        if nightMode {
            pdfView.layerUsesCoreImageFilters = true
            var filters: [CIFilter] = []
            if let invert = CIFilter(name: "CIColorInvert") { filters.append(invert) }
            if let hue = CIFilter(name: "CIHueAdjust") {
                hue.setValue(Float.pi, forKey: kCIInputAngleKey)
                filters.append(hue)
            }
            pdfView.contentFilters = filters
        } else {
            pdfView.contentFilters = []
        }
    }

    // MARK: - 색인 (헷갈린 곳 / 메모)

    private func refreshIndex() {
        var conf: [UUID: IndexItem] = [:]
        var order: [UUID] = []
        var nts: [IndexItem] = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for a in page.annotations {
                guard let tag = EngramTag(a.userName) else { continue }
                if tag.kind == .highlight, tag.mark == .confusion {
                    let t = TextContext.normalize(page.selection(for: a.bounds)?.string ?? "")
                    if conf[tag.id] != nil {
                        conf[tag.id]?.text += " " + t
                    } else {
                        conf[tag.id] = IndexItem(id: tag.id, page: i, text: t, rect: a.bounds)
                        order.append(tag.id)
                    }
                } else if tag.kind == .question {
                    nts.append(IndexItem(id: tag.id, page: i, text: a.contents ?? "", rect: a.bounds))
                }
            }
        }
        confusions = order.compactMap { conf[$0] }
        notes = nts
    }

    // MARK: - 글자 인식 (스캔본)

    func pageHasText(_ page: PDFPage) -> Bool { PageOCR.hasText(page) }

    private func checkPageText() {
        guard let page = document.page(at: currentPage) else {
            pageWithoutText = false
            return
        }
        let none = !PageOCR.hasText(page) && !isNotePage(currentPage)
        if none != pageWithoutText { pageWithoutText = none }
    }

    /// 위쪽 배너로 글자 인식을 권할지
    var offersTextRecognition: Bool {
        pageWithoutText && !isPractice && store.document(docID)?.textChecked != true
    }

    func dismissTextRecognition() {
        store.updateDocument(docID) { $0.textChecked = true }
        objectWillChange.send()
    }

    /// 글자 없는 페이지를 모두 읽어 글자층을 입힌 페이지로 바꾼다.
    /// 읽은 페이지 수를 돌려준다 (저장할 수 없으면 -1). 바꾸기 전 파일은 Backups 에 둔다.
    @MainActor
    func recognizeText(progress: @escaping (String) -> Void) async -> Int {
        flush()
        guard saveError == nil, let source = CGPDFDocument(url as CFURL) else { return -1 }
        // 파일과 화면의 페이지 순서가 같아야 하므로, 끝날 때까지 페이지를 넣고 빼지 못하게 한다
        ocrRunning = true
        ocrCancelled = false
        defer { ocrRunning = false }
        (pdfView.window?.undoManager ?? knownUndo)?.removeAllActions(withTarget: self)

        var targets: [(page: PDFPage, index: Int)] = []
        for i in 0..<document.pageCount {
            guard let p = document.page(at: i), !PageOCR.hasText(p), !isNotePage(i) else { continue }
            targets.append((p, i))
        }
        guard !targets.isEmpty else { return 0 }
        backupOriginal()

        var made: [(page: PDFPage, data: Data)] = []
        for (n, target) in targets.enumerated() {
            if ocrCancelled { break }
            progress("글자 읽는 중… \(n + 1)/\(targets.count)쪽")
            let index = target.index
            let result = await Task.detached(priority: .userInitiated) {
                PageOCR.process(source, index: index)
            }.value
            if let result { made.append((target.page, result.data)) }
        }
        // 끝까지 읽었을 때만 "다 했다"고 적는다. 중간에 그만뒀으면 나중에 이어서 할 수 있다.
        if !ocrCancelled { store.updateDocument(docID) { $0.textChecked = true } }
        guard !made.isEmpty else {
            checkPageText()
            return 0
        }
        progress("페이지 정리하는 중…")
        replacePages(made)
        return made.count
    }

    /// 새 페이지로 바꾸고 필기는 그대로 옮긴다
    private func replacePages(_ made: [(page: PDFPage, data: Data)]) {
        let keep = currentPage
        recallPrompt = nil
        removeMasks { _ in true }
        for c in chips { c.page.removeAnnotation(c.chip) }
        chips = []

        for item in made {
            let old = item.page
            let at = document.index(for: old)
            guard at >= 0, at < document.pageCount,
                  let fresh = PDFDocument(data: item.data), let page = fresh.page(at: 0) else { continue }
            ocrSources.append(fresh)
            page.rotation = old.rotation
            for a in old.annotations where !(a is MaskAnnotation) && !(a is QuestionChip) {
                old.removeAnnotation(a)
                page.addAnnotation(a)
            }
            document.insert(page, at: at)
            document.removePage(at: at + 1)
            retargetOutline(from: old, to: page)
        }

        // 예전 페이지를 가리키는 되돌리기 기록은 더 쓸 수 없다
        (pdfView.window?.undoManager ?? knownUndo)?.removeAllActions(withTarget: self)
        outline = Self.buildOutline(document)
        notePageCache.removeAll()
        pdfView.layoutDocumentView()
        syncChips()
        applyRecall()
        refreshIndex()
        dirty = true
        revision += 1
        writePDF()
        if let p = document.page(at: keep) { pdfView.go(to: p) }
        checkPageText()
        // 글자가 새로 생겼으니 카드 후보도 다시 찾는다
        suggestions = nil
        aiCandidates = nil
        objectWillChange.send()
    }

    private func retargetOutline(from old: PDFPage, to new: PDFPage) {
        guard let root = document.outlineRoot else { return }
        func walk(_ node: PDFOutline, depth: Int) {
            guard depth < 8 else { return }
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                if let d = child.destination, d.page === old {
                    child.destination = PDFDestination(page: new, at: d.point)
                } else if let jump = child.action as? PDFActionGoTo, jump.destination.page === old {
                    child.action = PDFActionGoTo(destination: PDFDestination(page: new, at: jump.destination.point))
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
    }

    /// 바꾸기 전 파일을 Application Support/Engram/Backups 에 복사해 둔다
    private func backupOriginal() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Engram/Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let dest = dir.appendingPathComponent("\(safe) \(Int(Date().timeIntervalSince1970)).pdf")
        try? FileManager.default.copyItem(at: url, to: dest)
    }

    // MARK: - PDF 저장

    private func writePDF() {
        guard dirty else { return }
        // 펜·가리개를 그리는 중이면 미완성 획이 파일에 들어가지 않게 잠시 미룬다
        if liveInk != nil || liveRect != nil {
            let work = DispatchWorkItem { [weak self] in self?.writePDF() }
            saveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
            return
        }
        // 화면 전용 주석은 떼고 저장한 뒤 다시 붙인다 (같은 런루프 안이라 깜빡임 없음)
        let transient = masks + flashes
        for t in transient { t.page.removeAnnotation(t.mask) }
        let shownChips = chips
        for c in shownChips {
            c.page.removeAnnotation(c.chip)
            c.chip.source?.shouldDisplay = true     // 다른 PDF 앱에서는 표준 메모로 보이도록
        }
        defer {
            for t in transient { t.page.addAnnotation(t.mask) }
            for c in shownChips {
                c.chip.source?.shouldDisplay = false
                c.page.addAnnotation(c.chip)
            }
        }

        let fm = FileManager.default
        do {
            let tmpDir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: url, create: true)
            let tmp = tmpDir.appendingPathComponent(url.lastPathComponent)
            guard document.write(to: tmp) else {
                try? fm.removeItem(at: tmpDir)
                saveError = "PDF를 저장하지 못했어요."
                return
            }
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
            try? fm.removeItem(at: tmpDir)
            dirty = false
            saveError = nil
            CloudSync.shared.syncSoon()
        } catch {
            saveError = "저장하지 못했어요: \(error.localizedDescription)"
        }
    }
}
