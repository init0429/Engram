import AppKit
import SwiftUI

/// 복습 화면의 되돌리기 기록 주인 (UndoManager 는 클래스를 대상으로 기록한다)
final class ReviewUndoToken {}

/// 인출 연습 화면.
/// 기본 흐름: 앞면 → 떠올리기 → 정답 → 평가. 과목을 정하지 않았거나 과목별 복습을 꺼 둔 카드(기본값).
/// 과목별 복습을 켜고 과목을 정한 카드: 과목마다 효과가 확인된 단계를 거친다 (StudySubject.style, docs/SUBJECTS.md).
struct ReviewView: View {
    let request: ReviewRequest?
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var settings = StudySettings.shared
    @Environment(\.undoManager) private var undoManager

    /// 카드 한 장 안의 단계
    enum Phase: Equatable {
        /// 문서를 시작하며 중심 내용·흐름 떠올리기 (국어, 사회·역사)
        case intro(UUID)
        /// 어떤 개념·방법을 쓸지 정하기 (수학)
        case plan
        /// 직접 풀어 보기 (수학)
        case attempt
        /// 떠올리기 (써 보기, 줄 맞추기, 확신도 고르기 포함)
        case recall
        /// 정답 보고 평가
        case revealed
        /// 평가 뒤 설명 남기기
        case reflect
        /// 문서를 마치며 문제 만들기 (국어)
        case outro(UUID)
    }

    enum Field: Hashable {
        case answer, plan, reflect, intro, outroQuestion, outroAnswer
    }

    @State private var queue: [UUID] = []
    @State private var phase: Phase = .recall
    @State private var showImage = false
    @State private var reviewed = 0
    @State private var forgotten = 0
    @State private var started = false
    @State private var shownAt = Date()
    @State private var revealedAt = Date.distantPast
    @State private var totalThinking: TimeInterval = 0
    @State private var thinking: TimeInterval = 0
    @State private var editing: Card?
    /// 몰아보기: 풀어도 복습 일정이 바뀌지 않는다 (튜토리얼 연습 카드도 이렇게 푼다)
    @State private var cram = false
    /// 몰아보기에서 틀린 카드가 앞으로 몇 번 더 맞혀야 끝나는지 (연속 재학습)
    @State private var needCorrect: [UUID: Int] = [:]
    // 카드 한 장 안에서 쓰는 값
    @State private var typed = ""
    @State private var planText = ""
    @State private var parsons: [String] = []
    @State private var confidence: Confidence?
    @State private var stuck = false
    /// 방금 평가한 카드 (설명 남기기·문제 만들기 단계에서 쓴다)
    @State private var rated: Card?
    @State private var reflect: Reflect?
    @State private var reflectText = ""
    // 문서 단위 단계
    @State private var introText = ""
    @State private var introChecked = false
    @State private var introDone: Set<UUID> = []
    @State private var outroDone: Set<UUID> = []
    @State private var outroQuestion = ""
    @State private var outroAnswer = ""
    /// 이번 복습에서 문서마다 푼 카드 수
    @State private var blockCount: [UUID: Int] = [:]
    /// 확실하다고 고른 카드 수와 그중 맞힌 수 (끝날 때 보여 준다)
    @State private var sureTotal = 0
    @State private var sureRight = 0
    /// 이번 세션에서 확신했는데 틀린 카드 (다시 나오면 알려 준다)
    @State private var confidentMisses: Set<UUID> = []
    // 문제 카드: 고른 번호, 채점 결과(스스로 채점이면 nil), 틀린 이유
    @State private var chosen: Set<Int> = []
    @State private var problemResult: Bool?
    @State private var mistake: MistakeReason?
    @FocusState private var focus: Field?
    /// "10분만" 같은 시간 제한
    @State private var sessionStart = Date()
    @State private var limit: TimeInterval?
    @State private var timeUp = false
    @State private var undoToken = ReviewUndoToken()
    @State private var undoDepth = 0
    /// 이번 복습에 과목을 정하지 않은 카드가 있는지 (순서 메뉴를 보일지)
    @State private var plainInSession = false

    private var current: Card? {
        guard !timeUp else { return nil }
        for id in queue {
            if let c = store.card(id: id), !c.isSuspended { return c }
        }
        return nil
    }

    private var showsBack: Bool { phase == .revealed || phase == .reflect }

    /// 평가는 끝났고 설명 남기기·문제 만들기 중 (큐에서는 이미 다음 카드가 앞에 있다)
    private var betweenCards: Bool {
        switch phase {
        case .reflect, .outro: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.4))
        .overlay(alignment: .bottomLeading) {
            TutorialCoach()
                .padding(.leading, 16)
                .padding(.bottom, 92)
        }
        .navigationTitle(request?.title ?? "복습")
        .onAppear(perform: build)
        .onDisappear { undoManager?.removeAllActions(withTarget: undoToken) }
        .onChange(of: settings.reviewOrder) { _, _ in reorderRemaining() }
        .onChange(of: settings.subjectStages) { _, _ in reorderRemaining() }
        .sheet(item: $editing) { card in
            CardEditSheet(card: card)
                .environmentObject(app)
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .reflect:
            if let card = rated {
                reflectView(card)
            } else {
                cardOrFinished
            }
        case .outro(let docID):
            outroView(docID)
        case .intro(let docID):
            introView(docID)
        default:
            cardOrFinished
        }
    }

    @ViewBuilder
    private var cardOrFinished: some View {
        if let card = current {
            cardView(card)
        } else if started {
            finished
        } else {
            ProgressView()
        }
    }

    // MARK: 카드 방식

    private func subject(_ card: Card) -> StudySubject? {
        store.activeSubject(ofDoc: card.docID)
    }

    /// 글자로 답을 써 볼 수 있는 카드인지 (그림 카드는 안 됨)
    private func canType(_ card: Card) -> Bool {
        card.kind == .question || (card.kind == .cloze && card.hasTextCloze && !showImage)
    }

    private func style(_ card: Card) -> ReviewStyle {
        var st = subject(card)?.style(for: card) ?? ReviewStyle()
        if settings.askConfidence { st.confidence = true }
        // 카드 모양이 정하는 방식: 문제는 번호·답을 내고 채점, 서술형은 글로 쓰기, 순서는 줄 맞추기
        switch card.variant {
        case .problem:
            st.attempt = false
            st.input = .none
            st.confidence = false
            return st
        case .essay:
            st.attempt = false
            st.input = .essay
            return st
        case .sequence:
            st.attempt = false
            st.input = .parsons
            return st
        default:
            break
        }
        // 입력 방식을 과목이 정하지 않았으면 '써서 답하기' 설정을 따른다 (종이에 직접 푸는 카드는 빼고)
        if st.input == .none, !st.attempt, settings.typeAnswers, canType(card) { st.input = .line }
        if st.input == .line || st.input == .code, !canType(card) { st.input = .none }
        return st
    }

    /// 외국어 질문 카드를 뒤집어서 (뜻 보고 낱말 떠올리기)
    private func reversed(_ card: Card) -> Bool {
        settings.languageReverse && card.kind == .question && subject(card) == .language
    }

    /// 떠올려야 하는 쪽
    private func expected(_ card: Card) -> String {
        reversed(card) ? card.prompt : card.answer
    }

    /// 줄 맞추기의 정답 줄: 순서 카드는 단계, 코드 카드는 코드 줄
    private func solutionLines(_ card: Card) -> [String] {
        if let steps = card.steps, steps.count >= 2 { return steps }
        return StudySubject.codeLines(expected(card))
    }

    /// 입력칸으로 바로 갈지
    private func typesFirst(_ card: Card, _ st: ReviewStyle) -> Bool {
        if card.problem?.answerKind == .short { return true }
        return st.input == .line || st.input == .code || st.input == .essay
    }

    // MARK: 큐

    private func build() {
        let now = Date()
        var cards: [Card]
        if let ids = request?.cardIDs {
            cards = ids.compactMap { store.card(id: $0) }.filter { !$0.isSuspended }
        } else if let set = request?.docIDs {
            cards = store.dueCards(now: now, docIDs: set)
        } else {
            cards = store.dueCards(now: now, docID: request?.docID)
        }
        let onlyPractice = !cards.isEmpty && cards.allSatisfy { store.isPractice($0.docID) }
        cram = request?.cram == true || onlyPractice
        cards = ReviewQueue.build(cards, subject: { store.activeSubject(ofDoc: $0) }, order: settings.reviewOrder,
                                  rank: ReviewQueue.documentRank(store))
        queue = cards.map(\.id)
        plainInSession = cards.contains { store.activeSubject(ofDoc: $0.docID) == nil }
        reviewed = 0
        forgotten = 0
        totalThinking = 0
        needCorrect = [:]
        introDone = []
        outroDone = []
        blockCount = [:]
        sureTotal = 0
        sureRight = 0
        confidentMisses = []
        limit = request?.minutes.map { TimeInterval($0 * 60) }
        timeUp = false
        sessionStart = now
        started = true
        beginCard()
    }

    /// 순서 설정을 바꾸면 지금 카드 뒤의 카드들을 다시 늘어놓는다
    private func reorderRemaining() {
        guard let cur = current else { return }
        let rest = queue.filter { $0 != cur.id }.compactMap { store.card(id: $0) }
        let ordered = ReviewQueue.build(rest, subject: { store.activeSubject(ofDoc: $0) }, order: settings.reviewOrder,
                                        rank: ReviewQueue.documentRank(store))
        queue = [cur.id] + ordered.map(\.id)
    }

    // MARK: 단계 넘기기

    private func focusSoon(_ field: Field?) {
        // 새 카드 화면이 그려진 다음에 입력칸으로 가야 한다
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = field }
    }

    /// 새 카드가 앞에 왔을 때
    private func beginCard() {
        typed = ""
        planText = ""
        reflectText = ""
        reflect = nil
        confidence = nil
        stuck = false
        chosen = []
        problemResult = nil
        mistake = nil
        guard let card = current else {
            phase = .recall
            parsons = []
            return
        }
        showImage = !card.hasTextCloze
        if let s = subject(card), s.opensWithRecall, !introDone.contains(card.docID) {
            // 카드가 몇 장 안 되면 글 전체를 떠올릴 만큼은 아니다
            if cardsInQueue(of: card.docID) >= 3 {
                introText = ""
                introChecked = false
                phase = .intro(card.docID)
                focusSoon(.intro)
                return
            }
            introDone.insert(card.docID)
        }
        startStages(card)
    }

    private func cardsInQueue(of docID: UUID) -> Int {
        let ids = Set(store.cards(docID: docID).map(\.id))
        return Set(queue).intersection(ids).count
    }

    private func startStages(_ card: Card) {
        let st = style(card)
        parsons = st.input == .parsons ? ParsonsBoard.shuffled(solutionLines(card)) : []
        if st.plan {
            phase = .plan
            focusSoon(.plan)
        } else if st.attempt {
            phase = .attempt
            focusSoon(nil)
        } else {
            phase = .recall
            focusSoon(typesFirst(card, st) ? .answer : nil)
        }
        shownAt = Date()
    }

    private func checkIntro() {
        introChecked = true
        focus = nil
    }

    private func endIntro(_ docID: UUID) {
        introDone.insert(docID)
        focus = nil
        if let card = current {
            startStages(card)
        } else {
            phase = .recall
        }
    }

    private func endPlan() {
        guard phase == .plan, let card = current else { return }
        let st = style(card)
        if st.attempt {
            phase = .attempt
            focusSoon(nil)
        } else {
            phase = .recall
            focusSoon(typesFirst(card, st) ? .answer : nil)
        }
    }

    private func endAttempt(stuck: Bool) {
        guard phase == .attempt else { return }
        self.stuck = stuck
        reveal()
    }

    /// 써 본 답을 다 썼을 때: 확신도를 골라야 하면 입력칸에서 나와 고르게 한다
    private func submitAnswer(_ st: ReviewStyle) {
        if st.confidence {
            focus = nil
        } else {
            reveal()
        }
    }

    /// 문제 카드: 고른 번호·쓴 답을 채점하고 정답을 보인다
    private func submitProblem() {
        guard phase == .recall, let card = current, let spec = card.problem else { return }
        problemResult = spec.grade(chosen: chosen, typed: typed)
        reveal()
    }

    private func reveal(_ conf: Confidence? = nil) {
        guard phase == .recall || phase == .attempt, let card = current else { return }
        if style(card).confidence { confidence = conf ?? .maybe }
        thinking = Date().timeIntervalSince(shownAt)
        totalThinking += thinking
        focus = nil
        revealedAt = Date()
        withAnimation(.easeOut(duration: 0.15)) { phase = .revealed }
    }

    /// 되돌리기에 필요한 평가 전 상태
    private struct Step {
        let before: Card
        let event: ReviewEvent?
        let newLogged: Bool
        let queue: [UUID]
        let reviewed: Int
        let forgotten: Int
        let needCorrect: [UUID: Int]
        let totalThinking: TimeInterval
        let typed: String
        let planText: String
        let sureTotal: Int
        let sureRight: Int
        let blockCount: [UUID: Int]
        let confidentMisses: Set<UUID>
    }

    private func rate(_ rating: Rating) {
        guard phase == .revealed, var card = current else { return }
        // 정답을 보자마자 같은 키가 한 번 더 눌려 평가되는 것을 막는다
        guard Date().timeIntervalSince(revealedAt) > 0.25 else { return }
        let now = Date()
        let before = card
        let queueBefore = queue, reviewedBefore = reviewed, forgottenBefore = forgotten
        let needBefore = needCorrect, thinkingBefore = totalThinking - thinking
        let sureBefore = sureTotal, sureRightBefore = sureRight, blockBefore = blockCount

        Tutorial.shared.complete(.review)
        reviewed += 1
        if rating == .again { forgotten += 1 }
        let kind: ReviewKind = cram ? (request?.pretest == true ? .pretest : .cram) : .review
        let event = store.logReview(card, rating: rating, seconds: thinking, kind: kind,
                                    confidence: confidence,
                                    mistake: card.problem != nil && rating == .again ? mistake : nil, at: now)
        var newLogged = false

        queue.removeAll { $0 == card.id }
        var dueSoon = false
        if cram {
            // 몰아보기: 일정은 그대로. 틀린 카드는 두 번 맞혀야 끝난다 (연속 재학습)
        } else {
            let wasNew = card.srs.phase == .new
            card.srs = Scheduler.next(card, rating, now: now)
            store.updateCard(card)
            if wasNew {
                store.logNewIntroduced(docID: card.docID, at: now)
                newLogged = !store.isPractice(card.docID)
            }
            // 학습 단계(몇 분 뒤 다시)인 카드는 이번 세션 안에서 조금 뒤에 다시 등장
            dueSoon = card.srs.due.timeIntervalSince(now) < 20 * 60
        }
        // 다시 낼지: 몰아보기에서 틀린 카드, 몇 분 뒤 다시 익히는 카드, 확신했는데 틀린 카드 (SessionRequeue)
        let requeue = SessionRequeue.decide(rating: rating, confidence: confidence, cram: cram,
                                            needCorrect: needCorrect[card.id], dueSoon: dueSoon)
        if cram { needCorrect[card.id] = requeue?.needCorrect }
        if let requeue { queue.insert(card.id, at: min(queue.count, requeue.after)) }
        let missesBefore = confidentMisses
        if confidence == .sure {
            sureTotal += 1
            if rating != .again { sureRight += 1 }
        }
        if confidence == .sure, rating == .again { confidentMisses.insert(card.id) }
        blockCount[card.docID, default: 0] += 1

        registerUndo(Step(before: before, event: event, newLogged: newLogged, queue: queueBefore,
                          reviewed: reviewedBefore, forgotten: forgottenBefore, needCorrect: needBefore,
                          totalThinking: thinkingBefore, typed: typed, planText: planText,
                          sureTotal: sureBefore, sureRight: sureRightBefore, blockCount: blockBefore,
                          confidentMisses: missesBefore))

        rated = before
        if let r = reflectPrompt(for: before, rating: rating) {
            reflect = r
            reflectText = store.card(id: before.id)?.note ?? ""
            phase = .reflect
            focusSoon(.reflect)
            return
        }
        afterCard(before)
    }

    /// 평가 뒤 설명을 남길지 — 틀렸거나 어려웠을 때만 묻는다
    private func reflectPrompt(for card: Card, rating: Rating) -> Reflect? {
        // 확신했는데 틀렸다: 정답을 확인하면 오히려 잘 고쳐지는 때 (과다 교정 효과)
        if confidence == .sure, rating == .again {
            return Reflect(title: "확신했는데 틀렸어요",
                           prompt: "어떻게 잘못 알고 있었는지 적어 두세요. 확신했다가 틀린 건 정답을 확인하면 오히려 잘 고쳐져요.",
                           ratings: [.again])
        }
        guard let r = style(card).reflect, r.ratings.contains(rating) else { return nil }
        return r
    }

    private func finishReflect(save: Bool) {
        guard phase == .reflect else { return }
        let card = rated
        if save, let card {
            let text = reflectText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, var latest = store.card(id: card.id), latest.note != text {
                latest.note = text
                store.updateCard(latest)
            }
        }
        focus = nil
        if let card {
            afterCard(card)
        } else {
            advance()
        }
    }

    /// 카드 하나를 끝냈다. 국어 글을 다 풀었으면 문제를 하나 만들어 본다.
    private func afterCard(_ card: Card) {
        if let s = subject(card), s.closesWithQuestion, !outroDone.contains(card.docID),
           (blockCount[card.docID] ?? 0) >= 3, nextCardLeaves(card.docID) {
            outroQuestion = ""
            outroAnswer = ""
            phase = .outro(card.docID)
            focusSoon(.outroQuestion)
            return
        }
        advance()
    }

    /// 이 문서 카드가 큐에 더 없는지 (틀려서 다시 나올 카드가 남아 있으면 아직 끝난 게 아니다)
    private func nextCardLeaves(_ docID: UUID) -> Bool {
        !queue.contains { id in
            guard let c = store.card(id: id), !c.isSuspended else { return false }
            return c.docID == docID
        }
    }

    private func finishOutro(_ docID: UUID, create: Bool) {
        guard phase == .outro(docID) else { return }
        outroDone.insert(docID)
        if create {
            let q = outroQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
            let a = outroAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty && !a.isEmpty {
                let page = (rated?.docID == docID ? rated?.page : nil) ?? 0
                app.addQuestion(docID: docID, page: page, question: q, answer: a)
            }
        }
        focus = nil
        advance()
    }

    // MARK: 되돌리기 (⌘Z)

    private func registerUndo(_ step: Step) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: undoToken) { _ in
            self.restore(step)
        }
        undoManager.setActionName("카드 평가")
        undoDepth += 1
    }

    /// 평가하기 전으로: 카드 일정·기록을 되돌리고 그 카드를 다시 앞면으로
    private func restore(_ step: Step) {
        Store.shared.undoReview(step.event, restoring: step.before, newIntroduced: step.newLogged)
        queue = step.queue
        reviewed = step.reviewed
        forgotten = step.forgotten
        needCorrect = step.needCorrect
        totalThinking = step.totalThinking
        sureTotal = step.sureTotal
        sureRight = step.sureRight
        blockCount = step.blockCount
        confidentMisses = step.confidentMisses
        timeUp = false
        undoDepth = max(0, undoDepth - 1)
        beginCard()
        typed = step.typed
        planText = step.planText
    }

    private func skip() {
        guard let card = current else { return }
        queue.removeAll { $0 == card.id }
        queue.append(card.id)
        advance()
    }

    private func advance() {
        // 다른 곳에서 지워졌거나 보류된 카드는 큐에서 뺀다
        queue.removeAll { id in store.card(id: id).map { $0.isSuspended } ?? true }
        if let limit, !queue.isEmpty, Date().timeIntervalSince(sessionStart) >= limit {
            timeUp = true
        }
        beginCard()
    }

    // MARK: 머리

    private var header: some View {
        let left = Set(queue).count
        let shown = betweenCards ? rated : current
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(request?.title ?? "전체 복습").font(.headline)
                    if cram {
                        badge("몰아보기", .orange, help: "풀어도 복습 일정은 바뀌지 않아요. 틀린 카드는 두 번 맞혀야 끝나요.")
                    }
                    if let m = request?.minutes {
                        badge("\(m)분", .blue, help: "\(m)분이 지나면 지금 카드까지만 풀고 끝나요")
                    }
                    if let card = shown, let s = subject(card) {
                        subjectBadge(s)
                    }
                }
                Text(started && !timeUp ? progressText(left) : " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            if undoDepth > 0 {
                Button {
                    undoManager?.undo()
                } label: {
                    Label("되돌리기", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help("방금 한 평가 되돌리기 (⌘Z)")
            }
            optionsMenu(shown)
            if !betweenCards, let card = current, let doc = store.document(card.docID) {
                Button {
                    app.jump(to: card)
                } label: {
                    Label("\(doc.title) p.\(card.page + 1)", systemImage: "arrow.up.forward.square")
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)
                .help("원문에서 보기")

                Menu {
                    Button("건너뛰기") { skip() }
                    if card.kind != .occlusion || card.problem != nil {
                        Button("카드 고치기…") { editing = card }
                    }
                    Button("보류 (복습에서 빼기)") {
                        store.setSuspended(card.id, true)
                        queue.removeAll { $0 == card.id }
                        advance()
                    }
                    Divider()
                    Button("카드 삭제", role: .destructive) {
                        app.deleteCard(card)
                        queue.removeAll { $0 == card.id }
                        advance()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("카드 메뉴")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    /// 써서 답하기, 과목 없는 카드 순서, 외국어 방향
    private func optionsMenu(_ card: Card?) -> some View {
        Menu {
            Toggle("써서 답하기", isOn: $settings.typeAnswers)
            if plainInSession {
                Picker(settings.subjectStages ? "과목 없는 카드 순서" : "카드 순서", selection: $settings.reviewOrder) {
                    ForEach(ReviewOrder.allCases) { o in Text(o.label).tag(o) }
                }
            }
            if let card, subject(card) == .language {
                Toggle("외국어: 뜻 보고 낱말 떠올리기", isOn: $settings.languageReverse)
            }
        } label: {
            Label("보기", systemImage: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("써서 답하기, 카드 순서")
    }

    private func progressText(_ left: Int) -> String {
        var s = "남은 카드 \(left)장"
        if left > 0 { s += " (약 \(store.minutes(forCards: left))분)" }
        s += ", 끝낸 카드 \(reviewed)장"
        let again = needCorrect.values.filter { $0 > 0 }.count
        if cram && again > 0 { s += ", 다시 맞힐 카드 \(again)장" }
        return s
    }

    private func badge(_ text: String, _ color: Color, help: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
            .help(help)
    }

    // MARK: 카드

    @ViewBuilder
    private func cardView(_ card: Card) -> some View {
        let st = style(card)
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    Spacer(minLength: 16)
                    if subject(card) != nil, Guidance.showsStageTrail(guidance) {
                        let trail = trailSteps(st)
                        StageTrail(steps: trail.steps, current: trail.current)
                    }
                    if card.isLeech {
                        LeechNote(card: card) { editing = card }
                            .frame(maxWidth: 760)
                    }
                    if confidentMisses.contains(card.id), phase == .recall || phase == .attempt {
                        Label("아까 확신했는데 틀렸던 카드예요. 이번에는 정답을 떠올려 보세요.",
                              systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    face(card, hideAnswer: st.input == .code || card.variant == .sequence)
                        .frame(maxWidth: 760)
                    stageBody(card, st)
                        .frame(maxWidth: 760)
                    if card.kind == .cloze {
                        Button(showImage ? "텍스트로 보기" : "원문 이미지로 보기") { showImage.toggle() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .disabled(!card.hasTextCloze)
                            .opacity(card.hasTextCloze ? 1 : 0)
                    }
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
            }
            Divider()
            controls(card, st)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
        .id(card.id)
    }

    /// 안내 수준 — 복습이 쌓이면 단계 표시와 단축키 안내를 줄인다
    private var guidance: GuidanceLevel { settings.guidanceLevel(reviews: store.reviewLog.count) }
    private var keyHints: Bool { settings.showsKeyHints(reviews: store.reviewLog.count) }

    /// 이 카드의 단계와 지금 위치
    private func trailSteps(_ st: ReviewStyle) -> (steps: [String], current: Int) {
        var steps: [String] = []
        if st.plan { steps.append("방법 고르기") }
        if st.attempt {
            steps.append("직접 풀기")
        } else {
            switch st.input {
            case .parsons: steps.append("줄 맞추기")
            case .code, .line, .essay: steps.append("써 보기")
            case .none: steps.append(st.confidence ? "떠올리고 확신도 고르기" : "떠올리기")
            }
        }
        steps.append("정답 보고 평가")
        if st.reflect != nil { steps.append("틀렸으면 설명 남기기") }
        let solve = st.plan ? 1 : 0
        let index: Int
        switch phase {
        case .plan: index = 0
        case .attempt, .recall, .intro: index = solve
        case .revealed: index = solve + 1
        case .reflect, .outro: index = solve + 2
        }
        return (steps, min(index, steps.count - 1))
    }

    @ViewBuilder
    private func face(_ card: Card, hideAnswer: Bool) -> some View {
        if card.problem != nil {
            ProblemFace(card: card)
        } else {
            plainFace(card, hideAnswer: hideAnswer)
        }
    }

    @ViewBuilder
    private func plainFace(_ card: Card, hideAnswer: Bool) -> some View {
        switch card.kind {
        case .question:
            let rev = reversed(card)
            let code = subject(card) == .computing
            VStack(alignment: .leading, spacing: 18) {
                Label(rev ? "뜻 보고 떠올리기" : "질문", systemImage: rev ? "arrow.left.arrow.right" : "questionmark.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.purple)
                Text(rev ? card.answer : card.prompt)
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .textSelection(.enabled)
                if showsBack && !hideAnswer {
                    Divider()
                    Text(rev ? card.prompt : card.answer)
                        .font(code ? .system(size: 15, design: .monospaced) : .system(size: 19, design: .serif))
                        .textSelection(.enabled)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .textBackgroundColor)))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

        case .cloze where card.hasTextCloze && !showImage:
            VStack(alignment: .leading, spacing: 14) {
                if let m = card.mark {
                    Label(m.label, systemImage: m.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(m.color)
                }
                if showsBack {
                    clozeBack(card)
                        .font(.system(size: 22, design: .serif))
                        .lineSpacing(6)
                        .textSelection(.enabled)
                } else {
                    Text(TextContext.clozeFront(card))
                        .font(.system(size: 22, design: .serif))
                        .lineSpacing(6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .textBackgroundColor)))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

        default:
            if let img = PageImageCache.shared.image(for: card, masked: !showsBack) {
                VStack(spacing: 10) {
                    if !showsBack, SketchRegion.canSketch(card), let guide = card.sketch, !guide.isEmpty {
                        // 맥에는 펜슬이 없으니 종이에 그려 보게 한다 (iPad 에서는 그림판으로 겹쳐 볼 수 있다)
                        Label("종이에 그려 보고 정답과 견줘 보세요: \(guide)", systemImage: "pencil.and.scribble")
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxHeight: 460)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                }
            } else {
                ContentUnavailableView("원본 PDF를 찾을 수 없어요", systemImage: "doc.questionmark",
                                       description: Text("파일을 옮겼다면 라이브러리에서 다시 연결해 주세요."))
            }
        }
    }

    private func clozeBack(_ card: Card) -> Text {
        guard let r = card.prompt.range(of: card.answer) else { return Text(card.prompt) }
        let tint = card.mark?.color ?? .accentColor
        let before = Text(String(card.prompt[..<r.lowerBound]))
        let answer = Text(String(card.prompt[r]))
            .fontWeight(.bold)
            .foregroundColor(tint)
            .underline(true, color: tint.opacity(0.5))
        let after = Text(String(card.prompt[r.upperBound...]))
        return before + answer + after
    }

    // MARK: 단계별 가운데 부분

    @ViewBuilder
    private func stageBody(_ card: Card, _ st: ReviewStyle) -> some View {
        switch phase {
        case .plan:
            VStack(alignment: .leading, spacing: 8) {
                Text("이 문제에 어떤 개념이나 공식, 풀이 방법을 쓸까요?")
                    .font(.callout.weight(.semibold))
                TextField("", text: $planText, prompt: Text("예: 근의 공식, 치환적분, 귀류법"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                    .focused($focus, equals: .plan)
                    .onSubmit(endPlan)
            }
        case .attempt:
            VStack(alignment: .leading, spacing: 8) {
                if !planText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    NoteBox(title: "고른 방법", text: planText)
                }
                Label("종이나 필기 페이지에 끝까지 풀어 보세요. 틀려도 괜찮아요. 먼저 풀어 본 다음 풀이를 보면 더 깊이 이해돼요.",
                      systemImage: "pencil.and.outline")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .recall:
            if let spec = card.problem {
                problemInput(spec)
            } else {
                answerInput(card, st)
            }
        case .revealed, .reflect:
            if let spec = card.problem {
                problemBack(card, spec)
            } else {
                backExtras(card, st)
            }
        case .intro, .outro:
            EmptyView()
        }
    }

    @ViewBuilder
    private func answerInput(_ card: Card, _ st: ReviewStyle) -> some View {
        switch st.input {
        case .none:
            EmptyView()
        case .line:
            TextField("", text: $typed, prompt: Text(reversed(card) ? "낱말을 철자까지 써 보세요" : "떠오르는 답을 써 보세요"))
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor.opacity(focus == .answer ? 0.6 : 0.2))
                )
                .focused($focus, equals: .answer)
                .onSubmit { submitAnswer(st) }
        case .code:
            VStack(alignment: .leading, spacing: 4) {
                Text("결과나 코드를 직접 써 보세요").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $typed)
                    .font(.system(size: 14, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 120, maxHeight: 240)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                    .focused($focus, equals: .answer)
            }
        case .parsons:
            ParsonsBoard(lines: $parsons, solution: solutionLines(card), locked: false,
                         monospaced: card.variant != .sequence)
        case .essay:
            VStack(alignment: .leading, spacing: 4) {
                Text("답을 문장으로 써 보세요. 다 쓰면 채점 기준과 견줘 볼 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $typed)
                    .font(.system(size: 16))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 140, maxHeight: 280)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                    .focused($focus, equals: .answer)
            }
        }
    }

    /// 문제 카드: 번호 고르기, 답 쓰기, 또는 종이에 풀기
    @ViewBuilder
    private func problemInput(_ spec: ProblemSpec) -> some View {
        switch spec.answerKind {
        case .choice:
            VStack(spacing: 8) {
                ChoicePad(options: spec.options, multiple: (spec.choices ?? []).count > 1, chosen: $chosen)
                if (spec.choices ?? []).count > 1 {
                    Text("정답이 \((spec.choices ?? []).count)개예요. 모두 고르세요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .short:
            TextField("", text: $typed, prompt: Text("답을 써 보세요"))
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                .focused($focus, equals: .answer)
                .onSubmit(submitProblem)
        case .selfCheck:
            Label("종이나 필기 페이지에 끝까지 풀어 보세요. 다 풀면 정답과 풀이를 보고 스스로 채점해요.",
                  systemImage: "pencil.and.outline")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 문제 카드 뒷면: 결과, 정답·풀이, 틀렸으면 이유
    @ViewBuilder
    private func problemBack(_ card: Card, _ spec: ProblemSpec) -> some View {
        VStack(spacing: 12) {
            ProblemResultView(card: card, spec: spec, correct: problemResult, typed: typed, chosen: $chosen)
            if phase == .revealed, problemResult != true {
                MistakePicker(reason: $mistake)
            }
            if card.hasNote, let note = card.note {
                NoteBox(title: "지난번에 남긴 설명", text: note)
            }
        }
    }

    /// 정답을 본 뒤: 내가 낸 답과 비교, 지난번 설명, 발음
    @ViewBuilder
    private func backExtras(_ card: Card, _ st: ReviewStyle) -> some View {
        VStack(spacing: 12) {
            if !planText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NoteBox(title: "내가 고른 방법 (풀이와 같은지 보세요)", text: planText)
            }
            if stuck {
                Label("막혔다면 '다시'나 '어려움'을 고르세요. 어디서 막혔는지 다음 단계에서 남길 수 있어요.",
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch st.input {
            case .line:
                AnswerComparison(typed: typed, answer: expected(card),
                                 exact: card.kind == .cloze || subject(card) == .language)
            case .code:
                CodeComparison(typed: typed, answer: expected(card))
            case .parsons:
                ParsonsBoard(lines: $parsons, solution: solutionLines(card), locked: true,
                             monospaced: card.variant != .sequence)
            case .essay:
                RubricCheck(typed: typed, elements: card.rubric ?? [])
            case .none:
                EmptyView()
            }
            if wantsFeedback(card, st) {
                AnswerFeedbackBox(question: card.prompt, answer: feedbackAnswer(card), attempt: typed)
                    .id(card.id)
            }
            if card.hasNote, let note = card.note {
                NoteBox(title: "지난번에 남긴 설명", text: note)
            }
            if subject(card) == .language, let foreign = Pronouncer.foreignText(card) {
                Button {
                    Pronouncer.speak(foreign)
                } label: {
                    Label("발음 듣기", systemImage: "speaker.wave.2")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 설명형 답을 직접 써 봤을 때만 빠진 점을 짚어 준다 (빈칸·외국어 낱말은 글자 비교로 충분하다)
    private func wantsFeedback(_ card: Card, _ st: ReviewStyle) -> Bool {
        guard card.kind != .cloze, card.problem == nil, subject(card) != .language else { return false }
        guard typed.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return false }
        switch st.input {
        case .essay: return true
        case .line, .code: return expected(card).count >= 8
        case .parsons, .none: return false
        }
    }

    private func feedbackAnswer(_ card: Card) -> String {
        let rubric = card.rubric ?? []
        return rubric.isEmpty ? expected(card) : expected(card) + "\n채점 기준: " + rubric.joined(separator: ", ")
    }

    /// 위쪽 과목 표시
    private func subjectBadge(_ s: StudySubject) -> some View {
        let steps: String = s.steps.joined(separator: " → ")
        let help: String = steps + "\n순서: " + s.order.label
        let tint: Color = s.color
        return Label(s.label, systemImage: s.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.15)))
            .foregroundStyle(tint)
            .help(help)
    }

    // MARK: 아래 버튼

    @ViewBuilder
    private func controls(_ card: Card, _ st: ReviewStyle) -> some View {
        switch phase {
        case .plan:
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button("건너뛰기") {
                        planText = ""
                        endPlan()
                    }
                    Button(action: endPlan) {
                        Text("다음").frame(width: 160)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                Text("방법을 먼저 고르면 비슷한 문제를 구별하는 힘이 생겨요 (↩)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .attempt:
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button("막혔어요") { endAttempt(stuck: true) }
                        .controlSize(.large)
                    Button {
                        endAttempt(stuck: false)
                    } label: {
                        Text("다 풀었어요").frame(width: 180)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.space, modifiers: [])
                }
                if keyHints {
                    Text("다 풀면 스페이스를 눌러 풀이와 비교해요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .recall:
            if let spec = card.problem {
                problemControls(spec)
            } else {
                recallControls(st)
            }
        case .revealed:
            if card.problem != nil {
                problemRating()
            } else {
                ratingButtons(card)
            }
        case .reflect, .intro, .outro:
            EmptyView()
        }
    }

    @ViewBuilder
    private func recallControls(_ st: ReviewStyle) -> some View {
        if st.confidence {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ForEach([Confidence.sure, .maybe, .unsure], id: \.rawValue) { c in
                        Button {
                            reveal(c)
                        } label: {
                            Text(c.label).frame(width: 110)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .keyboardShortcut(focus == .answer
                                          ? nil
                                          : KeyboardShortcut(KeyEquivalent(Character(String(c.rawValue))), modifiers: []))
                    }
                }
                if keyHints {
                    Text(focus == .answer
                         ? "다 쓰고 ↩를 누른 다음, 얼마나 확실한지 고르면 정답이 보여요"
                         : "떠올린 답이 얼마나 확실한지 고르면 정답이 보여요 (1~3, 스페이스는 '아마도')")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // 습관대로 스페이스를 눌러도 넘어가게 ('아마도'로 친다)
                if focus != .answer {
                    Button("") { reveal(.maybe) }
                        .keyboardShortcut(.space, modifiers: [])
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
            }
        } else if st.input == .none {
            VStack(spacing: 8) {
                Button {
                    reveal()
                } label: {
                    Text("정답 보기").frame(width: 240)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.space, modifiers: [])

                if keyHints {
                    Text("답을 먼저 떠올려 보고 스페이스를 누르세요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // ↩ 로도 공개
                Button("") { reveal() }
                    .keyboardShortcut(.return, modifiers: [])
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        } else {
            VStack(spacing: 8) {
                Button {
                    reveal()
                } label: {
                    Text("정답 확인").frame(width: 240)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)

                Text(recallHint(st.input))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 문제 카드: 채점하기 (스스로 채점하는 문제는 풀이 보기)
    @ViewBuilder
    private func problemControls(_ spec: ProblemSpec) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if spec.answerKind != .selfCheck {
                    Button("모르겠어요") {
                        chosen = []
                        typed = ""
                        submitProblem()
                    }
                    .controlSize(.large)
                }
                Button(action: submitProblem) {
                    Text(spec.answerKind == .selfCheck ? "다 풀었어요" : "채점하기").frame(width: 200)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: spec.answerKind == .short ? .command : [])
                .disabled(spec.answerKind == .choice && chosen.isEmpty)
            }
            if keyHints {
                Text(spec.answerKind == .choice ? "번호를 고르고(1~\(min(spec.options, 9)) 키) ↩를 누르세요"
                     : spec.answerKind == .short ? "답을 쓰고 ↩를 누르세요" : "다 풀면 ↩를 눌러 풀이를 봐요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 문제 카드 평가: 자동 채점이면 결과대로, 스스로 채점이면 맞았는지 고른다
    @ViewBuilder
    private func problemRating() -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                switch problemResult {
                case .some(true):
                    Button { rate(.hard) } label: { Text("어렵게 맞혔어요").frame(width: 140) }
                        .controlSize(.large)
                        .keyboardShortcut("1", modifiers: [])
                    Button { rate(.good) } label: { Text("다음").frame(width: 160) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: [])
                    Button { rate(.easy) } label: { Text("쉬웠어요").frame(width: 110) }
                        .controlSize(.large)
                        .keyboardShortcut("3", modifiers: [])
                case .some(false):
                    Button("채점이 잘못됐어요") { problemResult = true }
                        .buttonStyle(.link)
                        .help("답은 맞는데 표기가 달라 틀렸다고 나왔으면 눌러요")
                    Button { rate(.again) } label: { Text("다음").frame(width: 200) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: [])
                case .none:
                    Button { rate(.again) } label: { Text("틀렸어요").frame(width: 150) }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.large)
                        .keyboardShortcut("1", modifiers: [])
                    Button { rate(.good) } label: { Text("맞았어요").frame(width: 150) }
                        .buttonStyle(.bordered)
                        .tint(.green)
                        .controlSize(.large)
                        .keyboardShortcut("2", modifiers: [])
                }
            }
            if problemResult != true, keyHints {
                Text("틀린 문제는 잊을 때쯤 다시 나와요. 두 번 이상 틀리면 카드 보관함의 '틀린 문제'에 모여요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func recallHint(_ input: AnswerInput) -> String {
        switch input {
        case .parsons: return "순서를 다 맞추면 ⌘↩를 누르세요"
        case .essay: return "다 쓰고 ⌘↩를 누르세요. 모르겠으면 비워 둬도 돼요"
        case .code: return "다 쓰고 ⌘↩를 누르세요. 모르겠으면 비워 둬도 돼요"
        default: return "써 보고 ↩를 누르세요. 모르겠으면 비워 두고 ↩"
        }
    }

    /// 두 버튼 모드에서는 "알았어요"가 "보통"과 같다 (FSRS 권장)
    @ViewBuilder
    private func ratingButtons(_ card: Card) -> some View {
        let now = Date()
        let two = settings.twoButtons
        let ratings: [Rating] = two ? [.again, .good] : Rating.allCases
        HStack(spacing: 10) {
            ForEach(ratings) { r in
                let next = Scheduler.next(card, r, now: now)
                let hint = cram ? (r == .again ? "곧 다시" : "통과") : Scheduler.label(from: now, to: next.due)
                let key: KeyEquivalent = two ? (r == .again ? KeyEquivalent("1") : KeyEquivalent("2")) : r.key
                Button {
                    rate(r)
                } label: {
                    VStack(spacing: 3) {
                        Text(two && r == .good ? "알았어요" : r.label).font(.headline)
                        Text(hint)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: two ? 150 : 104, height: 46)
                }
                .buttonStyle(.bordered)
                .tint(r.color)
                .keyboardShortcut(key, modifiers: [])
                .help(two ? (r == .again ? "떠오르지 않았어요 (1)" : "떠올랐어요 (2 또는 스페이스)") : "\(r.detail) (\(r.rawValue))")
            }
            if two {
                Button("") { rate(.good) }
                    .keyboardShortcut(.space, modifiers: [])
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: 평가 뒤 설명

    @ViewBuilder
    private func reflectView(_ card: Card) -> some View {
        let r = reflect
        VStack(spacing: 16) {
            Spacer(minLength: 20)
            Image(systemName: "text.bubble")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)
            Text(r?.title ?? "설명 남기기").font(.title2.bold())
            Text(r?.prompt ?? "")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
            if confidence == .sure, !expected(card).isEmpty {
                // 확신했던 오답: 정답을 눈에 띄게 (잘못 안 것을 바로잡는 때)
                VStack(spacing: 6) {
                    Text("정답")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(expected(card))
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.5)))
                .frame(maxWidth: 620)
            } else {
                Text(card.summary)
                    .font(.callout)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
            TextField("", text: $reflectText, prompt: Text("한 줄이면 충분해요"))
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                .frame(maxWidth: 620)
                .focused($focus, equals: .reflect)
                .onSubmit { finishReflect(save: true) }
            HStack(spacing: 10) {
                Button("건너뛰기") { finishReflect(save: false) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    finishReflect(save: true)
                } label: {
                    Text("저장하고 다음").frame(width: 160)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            Text("남긴 설명은 다음에 이 카드 뒷면에 같이 보여요. 카드 고치기에서 바꿀 수 있어요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 20)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 문서 단위: 시작할 때 떠올리기

    @ViewBuilder
    private func introView(_ docID: UUID) -> some View {
        let s = store.activeSubject(ofDoc: docID) ?? .korean
        let texts = s.openingPrompt(title: store.document(docID)?.title ?? "이 문서")
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label(texts.title, systemImage: s.symbol)
                    .font(.title2.bold())
                    .foregroundStyle(s.color)
                Text(texts.prompt)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !introChecked {
                    TextEditor(text: $introText)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 150, maxHeight: 260)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        .focused($focus, equals: .intro)
                    HStack {
                        Button("건너뛰기") { endIntro(docID) }
                        Spacer()
                        Button {
                            checkIntro()
                        } label: {
                            Text("다 썼어요 (⌘↩)").frame(minWidth: 140)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                    }
                    Text("먼저 보지 않고 떠올려 쓰면, 개념도를 그리며 정리하는 것보다 더 많이 남아요 (Karpicke & Blunt, 2011).")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    if !introText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        NoteBox(title: "방금 쓴 글", text: introText)
                    }
                    introFeedback(docID)
                    HStack {
                        Spacer()
                        Button {
                            endIntro(docID)
                        } label: {
                            Text("카드 풀기").frame(minWidth: 140)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .id("intro-\(docID.uuidString)")
    }

    /// 떠올려 쓴 것과 비교할 것: 페이지마다 써 둔 한 줄 정리, 이번에 풀 카드의 핵심
    @ViewBuilder
    private func introFeedback(_ docID: UUID) -> some View {
        let summaries = (store.document(docID)?.pageSummaries ?? [:]).sorted { $0.key < $1.key }
        let keys = Array(queue.compactMap { store.card(id: $0) }
            .filter { $0.docID == docID && $0.kind == .cloze }
            .prefix(12))
        VStack(alignment: .leading, spacing: 12) {
            Text("이것과 비교해 보세요").font(.headline)
            if !summaries.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("읽을 때 써 둔 한 줄 정리").font(.caption).foregroundStyle(.secondary)
                    ForEach(summaries.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("p.\(summaries[i].key + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .leading)
                            Text(summaries[i].value)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !keys.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("이번에 풀 카드의 핵심").font(.caption).foregroundStyle(.secondary)
                    FlowText(items: keys.map(\.answer))
                }
            }
            if summaries.isEmpty && keys.isEmpty {
                Text("비교할 정리가 아직 없어요. 읽을 때 '내 말로 한 줄'을 써 두면 여기서 비교할 수 있어요.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    // MARK: 문서 단위: 마칠 때 문제 만들기

    @ViewBuilder
    private func outroView(_ docID: UUID) -> some View {
        let title = store.document(docID)?.title ?? "이 글"
        let ready = !outroQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !outroAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 14) {
            Label("문제 하나 만들기", systemImage: "questionmark.bubble")
                .font(.title2.bold())
                .foregroundStyle(StudySubject.korean.color)
            Text("‘\(title)’ 카드를 다 풀었어요. 이 글로 시험 문제를 하나 낸다면 무엇을 물어볼까요? 만든 문제는 카드가 돼요.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("질문", text: $outroQuestion, prompt: Text("예: 글쓴이가 이 사례를 든 까닭은?"))
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .outroQuestion)
                .onSubmit { focus = .outroAnswer }
            TextField("답", text: $outroAnswer, prompt: Text("내가 생각하는 답"))
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .outroAnswer)
                .onSubmit { if ready { finishOutro(docID, create: true) } }
            HStack {
                Button("건너뛰기") { finishOutro(docID, create: false) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("카드로 만들기 (⌘↩)") { finishOutro(docID, create: true) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!ready)
            }
            Text("스스로 질문을 만들어 보는 연습은 읽기 이해를 높여요 (Rosenshine 외, 1996).")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: 620, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id("outro-\(docID.uuidString)")
    }

    // MARK: 끝

    private var returnDocID: UUID? {
        guard let id = request?.returnTo, store.document(id) != nil else { return nil }
        return id
    }

    private var correctRate: String {
        let rate: Double = Double(reviewed - forgotten) / Double(max(reviewed, 1))
        return percent(rate)
    }

    private var finished: some View {
        VStack(spacing: 18) {
            if timeUp {
                Image(systemName: "timer")
                    .font(.system(size: 46))
                    .foregroundStyle(.blue)
                Text("\(request?.minutes ?? 10)분 다 했어요").font(.title.bold())
                HStack(spacing: 28) {
                    stat("\(reviewed)", "복습한 카드")
                    stat(correctRate, "맞힌 비율")
                    stat("\(Set(queue).count)", "남은 카드")
                }
                Text("남은 카드는 다음에 해도 돼요. 오늘 조금이라도 했으면 연속 기록은 이어져요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("5분 더 하기") {
                    limit = Date().timeIntervalSince(sessionStart) + 5 * 60
                    timeUp = false
                    beginCard()
                }
            } else if reviewed == 0 {
                Image(systemName: "sparkles")
                    .font(.system(size: 46))
                    .foregroundStyle(.yellow)
                Text("지금 복습할 카드가 없어요").font(.title2.bold())
                if let next = store.nextDue {
                    Text("다음 복습: \(next.formatted(.relative(presentation: .named)))")
                        .foregroundStyle(.secondary)
                }
                Text("까먹을 때쯤 다시 나올 거예요. 그동안은 새로 읽어도 돼요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if store.newWaiting > 0 {
                    Text("오늘 새 카드 한도를 다 채웠어요. 남은 \(store.newWaiting)장은 내일부터 나와요.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.green)
                Text("복습 완료").font(.title.bold())
                HStack(spacing: 28) {
                    stat("\(reviewed)", "복습한 카드")
                    stat(correctRate, "맞힌 비율")
                    stat(formatDuration(totalThinking), "생각한 시간")
                    stat("\(store.dueWithin(hours: 24))", "하루 안에 또 볼 카드")
                }
                Text(cram
                     ? "몰아보기라서 복습 일정은 그대로예요. 틀린 카드는 두 번 맞힐 때까지 다시 풀었어요."
                     : (forgotten > 0
                        ? "틀린 \(forgotten)장은 조금 있다가 다시 나와요."
                        : "다 맞혔어요. 다음 복습까지 간격이 더 길어져요."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if sureTotal > 0 {
                    Text(calibrationText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            HStack(spacing: 10) {
                if let docID = returnDocID {
                    Button("홈으로") { app.selection = .home }
                    Button("문서로 돌아가기") { app.selection = .document(docID) }
                        .keyboardShortcut(.defaultAction)
                        .help(store.document(docID)?.title ?? "")
                } else {
                    Button("홈으로") { app.selection = .home }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 6)
        }
        .padding(40)
    }

    /// 확신한 만큼 맞혔는지 (아는 느낌과 실제로 아는 것의 차이)
    private var calibrationText: String {
        let rate = Int((Double(sureRight) / Double(max(sureTotal, 1)) * 100).rounded())
        let base = "확실하다고 고른 \(sureTotal)장 중 \(sureRight)장(\(rate)%)을 맞혔어요."
        return rate < 80 ? base + " 확실하다는 느낌보다 실제로는 덜 기억하고 있었어요." : base
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title2.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 짧은 낱말들을 줄바꿈하며 늘어놓기
struct FlowText: View {
    let items: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6, alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                Text(items[i])
                    .font(.callout)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.12)))
            }
        }
    }
}

/// 써서 답한 것과 정답을 나란히 — "아는 것 같은 느낌"과 실제로 맞힌 것을 비교하게 한다
struct AnswerComparison: View {
    let typed: String
    let answer: String
    /// 빈칸 카드처럼 정답이 짧아서 맞았는지 바로 비교할 수 있는 경우
    let exact: Bool

    private enum Verdict { case right, close, different, empty }

    private var verdict: Verdict {
        let t = Self.key(typed)
        guard !t.isEmpty else { return .empty }
        guard exact else { return .different }
        let a = Self.key(answer)
        if t == a { return .right }
        if t.count >= 2, a.contains(t) || t.contains(a) { return .close }
        return .different
    }

    /// 띄어쓰기·문장부호·대소문자는 빼고 비교
    static func key(_ s: String) -> String {
        var scalars = String.UnicodeScalarView()
        for u in s.lowercased().unicodeScalars where CharacterSet.alphanumerics.contains(u) {
            scalars.append(u)
        }
        return String(scalars)
    }

    var body: some View {
        let v = verdict
        VStack(alignment: .leading, spacing: 6) {
            Label(title(v), systemImage: symbol(v))
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint(v))
            if v != .empty {
                Text(typed)
                    .font(.system(size: 17))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint(v).opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint(v).opacity(0.3)))
    }

    private func title(_ v: Verdict) -> String {
        switch v {
        case .right: return "맞았어요"
        case .close: return "거의 맞았어요. 위의 정답과 비교해 보세요"
        case .different: return exact ? "정답과 달라요. 내가 쓴 답:" : "내가 쓴 답 (위의 정답과 비교해서 스스로 매겨 보세요)"
        case .empty: return "비워 뒀어요. 떠오르지 않았다면 '다시'를 고르세요"
        }
    }

    private func symbol(_ v: Verdict) -> String {
        switch v {
        case .right: return "checkmark.circle.fill"
        case .close: return "circle.lefthalf.filled"
        case .different: return exact ? "xmark.circle" : "pencil.line"
        case .empty: return "minus.circle"
        }
    }

    private func tint(_ v: Verdict) -> Color {
        switch v {
        case .right: return .green
        case .close: return .orange
        case .different: return exact ? .red : .secondary
        case .empty: return .secondary
        }
    }
}
