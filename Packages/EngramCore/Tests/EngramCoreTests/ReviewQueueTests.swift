#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import EngramCore

@Suite("카드 순서")
struct ReviewQueueTests {
    @Test("섞기: 복습 카드 3장마다 새 카드 1장")
    func mixedInterleavesNewCards() {
        let old = (0..<6).map { _ in makeCard(phase: .review) }
        let fresh = (0..<2).map { _ in makeCard(phase: .new) }
        var rng = SeededRandom(seed: 1)
        let out = ReviewQueue.mixed(old + fresh, using: &rng)

        #expect(out.count == 8)
        #expect(Set(out.map(\.id)) == Set((old + fresh).map(\.id)))
        let phases = out.map { $0.srs.phase == .new ? "N" : "O" }.joined()
        #expect(phases == "OOONOOON")
    }

    @Test("섞기: 한쪽만 있으면 그대로 다 나온다")
    func mixedWithOnlyOneKind() {
        var rng = SeededRandom(seed: 2)
        let fresh = (0..<4).map { _ in makeCard(phase: .new) }
        #expect(ReviewQueue.mixed(fresh, using: &rng).count == 4)
        #expect(ReviewQueue.mixed([], using: &rng).isEmpty)
    }

    @Test("섞기: 같은 씨앗이면 같은 순서")
    func mixedIsDeterministicWithSeed() {
        let cards = (0..<10).map { _ in makeCard() }
        var a = SeededRandom(seed: 7), b = SeededRandom(seed: 7)
        #expect(ReviewQueue.mixed(cards, using: &a).map(\.id) == ReviewQueue.mixed(cards, using: &b).map(\.id))
    }

    @Test("펼치기: 같은 문서 카드가 붙지 않게")
    func spreadAvoidsSameDocumentInARow() {
        let a = UUID(), b = UUID()
        let cards = [makeCard(doc: a), makeCard(doc: a), makeCard(doc: a), makeCard(doc: b), makeCard(doc: b)]
        let out = ReviewQueue.spread(cards)
        #expect(out.count == 5)
        for (x, y) in zip(out, out.dropFirst()) {
            #expect(x.docID != y.docID)
        }
    }

    @Test("펼치기: 문서가 하나뿐이면 다른 페이지를 먼저")
    func spreadFallsBackToPages() {
        let d = UUID()
        let cards = [makeCard(doc: d, page: 1), makeCard(doc: d, page: 1), makeCard(doc: d, page: 2)]
        let pages = ReviewQueue.spread(cards).map(\.page)
        #expect(pages == [1, 2, 1])
    }

    @Test("문서별로 모으기: 사이드바 순서대로, 문서 안에서는 섞기")
    func blockedGroupsByRank() {
        let a = UUID(), b = UUID()
        let cards = [makeCard(doc: b), makeCard(doc: a), makeCard(doc: b), makeCard(doc: a)]
        var rng = SeededRandom(seed: 3)
        let out = ReviewQueue.blocked(cards, rank: [a: 0, b: 1], using: &rng)
        #expect(out.map(\.docID) == [a, a, b, b])
    }

    @Test("위에서부터: 문서 → 페이지 → 위쪽 줄 → 왼쪽")
    func positionSortedReadsLikeAPage() {
        let a = UUID(), b = UUID()
        // PDF 좌표는 아래가 0 이라 maxY 가 클수록 위에 있다
        let top = makeCard(doc: a, page: 0, rect: CGRect(x: 300, y: 700, width: 50, height: 12))
        let topLeft = makeCard(doc: a, page: 0, rect: CGRect(x: 50, y: 701, width: 50, height: 12))
        let lower = makeCard(doc: a, page: 0, rect: CGRect(x: 10, y: 400, width: 50, height: 12))
        let nextPage = makeCard(doc: a, page: 1, rect: CGRect(x: 10, y: 800, width: 50, height: 12))
        let otherDoc = makeCard(doc: b, page: 0)
        let out = ReviewQueue.positionSorted([otherDoc, nextPage, lower, top, topLeft], rank: [a: 0, b: 1])
        #expect(out.map(\.id) == [topLeft, top, lower, nextPage, otherDoc].map(\.id))
    }

    @Test("묶음은 가장 오래 밀린 카드가 있는 것부터")
    func buildOrdersBlocksByEarliestDue() {
        let plainDoc = UUID(), mathDoc = UUID(), koreanDoc = UUID()
        let plain = makeCard(doc: plainDoc, due: t0)
        let math = makeCard(doc: mathDoc, due: t0.addingTimeInterval(-3 * day))
        let korean = makeCard(doc: koreanDoc, due: t0.addingTimeInterval(-1 * day))
        let subjects: [UUID: StudySubject] = [mathDoc: .math, koreanDoc: .korean]
        var rng = SeededRandom(seed: 4)
        let out = ReviewQueue.build([plain, korean, math], subject: { subjects[$0] }, order: .shuffled,
                                    rank: [:], using: &rng)
        #expect(out.map(\.id) == [math.id, korean.id, plain.id])
    }

    @Test("과목이 다르면 섞지 않는다")
    func buildKeepsSubjectsApart() {
        let mathDoc = UUID(), langDoc = UUID()
        let math = (0..<3).map { _ in makeCard(doc: mathDoc, due: t0) }
        let lang = (0..<3).map { _ in makeCard(doc: langDoc, due: t0.addingTimeInterval(-day)) }
        let subjects: [UUID: StudySubject] = [mathDoc: .math, langDoc: .language]
        var rng = SeededRandom(seed: 5)
        let out = ReviewQueue.build(math + lang, subject: { subjects[$0] }, order: .shuffled, rank: [:], using: &rng)
        #expect(out.map(\.docID) == [langDoc, langDoc, langDoc, mathDoc, mathDoc, mathDoc])
    }

    @Test("과목 없는 문서를 문서 순서대로")
    func buildPlainInDocumentOrder() {
        let d = UUID()
        let second = makeCard(doc: d, page: 2)
        let first = makeCard(doc: d, page: 0)
        var rng = SeededRandom(seed: 6)
        let out = ReviewQueue.build([second, first], subject: { _ in nil }, order: .document, rank: [d: 0], using: &rng)
        #expect(out.map(\.id) == [first.id, second.id])
    }

    @Test("사이드바 순서: 폴더 안 문서 → 폴더 밖 문서, 없는 폴더를 가리키면 밖으로")
    func documentRankFollowsSidebar() {
        let f1 = Folder(id: UUID(), name: "수학", colorIndex: 0, createdAt: t0)
        let f2 = Folder(id: UUID(), name: "국어", colorIndex: 1, createdAt: t0)
        let loose = DocumentRecord(id: UUID(), title: "밖", path: "/a", pageCount: 1)
        let inF2 = DocumentRecord(id: UUID(), title: "국어 1", path: "/b", pageCount: 1, folderID: f2.id)
        let inF1 = DocumentRecord(id: UUID(), title: "수학 1", path: "/c", pageCount: 1, folderID: f1.id)
        let orphan = DocumentRecord(id: UUID(), title: "고아", path: "/d", pageCount: 1, folderID: UUID())
        let rank = ReviewQueue.documentRank(folders: [f1, f2], documents: [loose, inF2, inF1, orphan])
        #expect(rank[inF1.id] == 0)
        #expect(rank[inF2.id] == 1)
        #expect(rank[loose.id] == 2)
        #expect(rank[orphan.id] == 3)
    }
}

@Suite("복습할 카드 고르기")
struct DueCardsTests {
    @Test("보류·아직 때가 안 된 카드는 빼고, 연습 문서는 범위를 정할 때만")
    func selectFiltersCards() {
        let practice = UUID(), real = UUID()
        let due = makeCard(doc: real, due: t0.addingTimeInterval(-60))
        let later = makeCard(doc: real, due: t0.addingTimeInterval(60))
        let held = makeCard(doc: real, due: t0.addingTimeInterval(-60), suspended: true)
        let practiceCard = makeCard(doc: practice, due: t0.addingTimeInterval(-60))
        let all = [due, later, held, practiceCard]

        let everywhere = DueCards.select(from: all, now: t0, docIDs: nil, practiceIDs: [practice], newSlotsLeft: nil)
        #expect(everywhere.map(\.id) == [due.id])

        let inPractice = DueCards.select(from: all, now: t0, docIDs: [practice], practiceIDs: [practice], newSlotsLeft: nil)
        #expect(inPractice.map(\.id) == [practiceCard.id])
    }

    @Test("새 카드는 하루 한도까지, 먼저 만든 것부터")
    func selectLimitsNewCards() {
        let d = UUID()
        let n1 = makeCard(doc: d, phase: .new, created: t0.addingTimeInterval(-300))
        let n2 = makeCard(doc: d, phase: .new, created: t0.addingTimeInterval(-200))
        let n3 = makeCard(doc: d, phase: .new, created: t0.addingTimeInterval(-100))
        let old = makeCard(doc: d, phase: .review, due: t0.addingTimeInterval(-10))
        let out = DueCards.select(from: [n3, old, n1, n2], now: t0, docIDs: nil, practiceIDs: [], newSlotsLeft: 2)
        #expect(out.map(\.id) == [old.id, n1.id, n2.id])

        let none = DueCards.select(from: [n3, n1], now: t0, docIDs: nil, practiceIDs: [], newSlotsLeft: 0)
        #expect(none.isEmpty)
    }

    @Test("연습 문서의 새 카드는 한도에 세지 않는다")
    func practiceNewCardsIgnoreLimit() {
        let practice = UUID()
        let cards = (0..<3).map { _ in makeCard(doc: practice, phase: .new) }
        let out = DueCards.select(from: cards, now: t0, docIDs: [practice], practiceIDs: [practice], newSlotsLeft: 0)
        #expect(out.count == 3)
    }

    @Test("하루 남은 새 카드 수")
    func newSlots() {
        #expect(DueCards.newSlotsLeft(limit: 0, introducedToday: 50) == nil)
        #expect(DueCards.newSlotsLeft(limit: 20, introducedToday: 5) == 15)
        #expect(DueCards.newSlotsLeft(limit: 20, introducedToday: 25) == 0)
    }

    @Test("앞으로 날마다 나올 복습 수 (밀린 건 오늘로)")
    func forecastBucketsByDay() {
        let cal = utcCalendar
        let cards = [
            makeCard(due: t0.addingTimeInterval(-3 * day)),
            makeCard(due: t0),
            makeCard(due: t0.addingTimeInterval(day)),
            makeCard(due: t0.addingTimeInterval(2 * day)),
            makeCard(due: t0.addingTimeInterval(30 * day)),
            makeCard(phase: .new, due: t0),
            makeCard(due: t0, suspended: true),
        ]
        #expect(DueCards.forecast(cards, days: 3, now: t0, calendar: cal) == [2, 1, 1])
    }
}

@Suite("세션 안에서 다시 내기")
struct SessionRequeueTests {
    @Test("확신했는데 틀린 카드는 일정과 상관없이 곧 한 번 더 묻는다")
    func confidentMiss() {
        let d = SessionRequeue.decide(rating: .again, confidence: .sure, cram: false, needCorrect: nil, dueSoon: false)
        #expect(d == SessionRequeue.Decision(after: 2))
        #expect(SessionRequeue.decide(rating: .again, confidence: .maybe, cram: false, needCorrect: nil,
                                      dueSoon: true) == SessionRequeue.Decision(after: 4))
        #expect(SessionRequeue.decide(rating: .good, confidence: .sure, cram: false, needCorrect: nil,
                                      dueSoon: false) == nil)
    }

    @Test("몰아보기에서 틀린 카드는 두 번 맞혀야 끝난다")
    func cram() {
        let first = SessionRequeue.decide(rating: .again, confidence: nil, cram: true, needCorrect: nil, dueSoon: false)
        #expect(first == SessionRequeue.Decision(after: 3, needCorrect: 2))
        let second = SessionRequeue.decide(rating: .good, confidence: nil, cram: true, needCorrect: 2, dueSoon: false)
        #expect(second == SessionRequeue.Decision(after: 5, needCorrect: 1))
        #expect(SessionRequeue.decide(rating: .good, confidence: nil, cram: true, needCorrect: 1, dueSoon: false) == nil)
    }
}
