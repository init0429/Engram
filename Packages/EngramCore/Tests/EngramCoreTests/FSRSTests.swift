import Foundation
import Testing
@testable import EngramCore

/// 기준값은 py-fsrs 6.3.4 의 scheduler.py 를 그대로 옮긴 Python 으로 계산했다.
@Suite("FSRS-6")
struct FSRSTests {
    let fsrs = FSRS(enableFuzz: false)
    var rng = SeededRandom(seed: 0)

    func close(_ a: Double, _ b: Double, _ tol: Double = 1e-5) -> Bool { abs(a - b) < tol }

    @Test("레퍼런스와 같은 간격 기록 (보통 6번, 다시 2번, 보통 5번)")
    mutating func referenceIntervalHistory() {
        // py-fsrs 테스트와 같은 시나리오: 2022-11-29 12:30 UTC 부터, 매번 다음 복습 날에 푼다
        var now = Date(timeIntervalSince1970: 1_669_725_000)
        var state = SRSState()
        var history: [Int] = []
        let ratings: [Rating] = [.good, .good, .good, .good, .good, .good, .again, .again,
                                 .good, .good, .good, .good, .good]
        for r in ratings {
            state = fsrs.review(state, r, now: now, using: &rng)
            history.append(Int((state.due.timeIntervalSince(now) / day).rounded(.down)))
            now = state.due
        }
        #expect(history == [0, 2, 11, 46, 163, 498, 0, 0, 2, 4, 7, 12, 21])
        #expect(close(state.stability, 20.770357))
        #expect(close(state.difficulty, 9.055760))
        #expect(state.reps == 13)
        #expect(state.lapses == 1)
    }

    @Test("첫 평가: 안정도·난이도·다음 단계")
    mutating func firstRatings() {
        let expected: [(Rating, Double, Double, SRSPhase, Int?, TimeInterval)] = [
            (.again, 0.212, 6.4133, .learning, 0, 60),
            (.hard, 1.2931, 5.112171, .learning, 0, 330),
            (.good, 2.3065, 2.118104, .learning, 1, 600),
            (.easy, 8.2956, 1.0, .review, nil, 8 * day),
        ]
        for (rating, s, d, phase, step, wait) in expected {
            let next = fsrs.review(SRSState(), rating, now: t0, using: &rng)
            #expect(close(next.stability, s), "\(rating)")
            #expect(close(next.difficulty, d), "\(rating)")
            #expect(next.phase == phase)
            #expect(next.step == step)
            #expect(next.due.timeIntervalSince(t0) == wait)
            #expect(next.lastReview == t0)
        }
    }

    @Test("복습 카드(안정도 5, 난이도 5)를 5일 뒤에 풀 때")
    mutating func reviewAfterFiveDays() {
        let before = SRSState(phase: .review, due: t0, stability: 5, difficulty: 5, reps: 3,
                              lastReview: t0.addingTimeInterval(-5 * day))
        let expected: [(Rating, Double, Double, SRSPhase, TimeInterval)] = [
            (.again, 0.953502, 8.341762, .relearning, 600),
            (.hard, 12.434214, 6.665995, .review, 12 * day),
            (.good, 17.361513, 4.990228, .review, 17 * day),
            (.easy, 28.151877, 3.314461, .review, 28 * day),
        ]
        for (rating, s, d, phase, wait) in expected {
            let next = fsrs.review(before, rating, now: t0, using: &rng)
            #expect(close(next.stability, s), "\(rating)")
            #expect(close(next.difficulty, d), "\(rating)")
            #expect(next.phase == phase)
            #expect(next.due.timeIntervalSince(t0) == wait)
            #expect(next.lapses == (rating == .again ? 1 : 0))
        }
    }

    @Test("같은 날 다시 보면 단기 안정도 (보통이면 줄지 않는다)")
    mutating func sameDayReview() {
        let before = SRSState(phase: .review, due: t0, stability: 5, difficulty: 5, reps: 3,
                              lastReview: t0.addingTimeInterval(-3 * 3600))
        let next = fsrs.review(before, .good, now: t0, using: &rng)
        #expect(close(next.stability, 5.0))
        #expect(close(next.difficulty, 4.990228))
    }

    @Test("목표 기억률에 따른 간격 (안정도 10일)")
    func intervalsByRetention() {
        #expect(FSRS(desiredRetention: 0.8).nextIntervalDays(stability: 10) == 33)
        #expect(FSRS(desiredRetention: 0.9).nextIntervalDays(stability: 10) == 10)
        #expect(FSRS(desiredRetention: 0.95).nextIntervalDays(stability: 10) == 4)
    }

    @Test("다시 익히는 중: 보통이면 복습으로 돌아가고, 어려움은 단계의 1.5배")
    mutating func relearningSteps() {
        let lapsed = SRSState(phase: .relearning, due: t0, stability: 1, difficulty: 7, reps: 5, lapses: 1,
                              lastReview: t0.addingTimeInterval(-600), step: 0)
        let hard = fsrs.review(lapsed, .hard, now: t0, using: &rng)
        #expect(hard.phase == .relearning)
        #expect(hard.due.timeIntervalSince(t0) == 900)
        let good = fsrs.review(lapsed, .good, now: t0, using: &rng)
        #expect(good.phase == .review)
        #expect(good.step == nil)
        #expect(good.due.timeIntervalSince(t0) >= day)
    }

    @Test("단계 정보가 없는 예전 익히는 중 카드도 첫 단계로 본다")
    mutating func learningWithoutStep() {
        let old = SRSState(phase: .learning, due: t0, stability: 2.3, difficulty: 5, reps: 1,
                           lastReview: t0.addingTimeInterval(-600))
        let next = fsrs.review(old, .good, now: t0, using: &rng)
        #expect(next.phase == .learning)
        #expect(next.step == 1)
    }

    @Test("간격 흔들기 범위")
    func fuzzRanges() {
        #expect(fsrs.fuzzRange(days: 1) == 1...1)
        #expect(fsrs.fuzzRange(days: 2) == 2...2)
        #expect(fsrs.fuzzRange(days: 3) == 2...4)
        #expect(fsrs.fuzzRange(days: 17) == 14...20)
        #expect(fsrs.fuzzRange(days: 100) == 93...107)
    }

    @Test("흔든 간격은 범위 안이고, 같은 카드·같은 횟수면 늘 같다")
    func fuzzIsBoundedAndStable() {
        let fuzzy = FSRS()
        let card = makeCard(due: t0)
        let range = fuzzy.fuzzRange(days: 17)
        for seed in 0..<200 {
            var g = SeededRandom(seed: UInt64(seed))
            #expect(range.contains(fuzzy.fuzzed(days: 17, using: &g)))
        }
        let a = Scheduler.schedule(card, .good, now: t0, retention: 0.9)
        let b = Scheduler.schedule(card, .good, now: t0, retention: 0.9)
        #expect(a == b)
    }

    @Test("레퍼런스 기본 매개변수 21개")
    func defaultParameters() {
        #expect(FSRS.defaultParameters.count == 21)
        #expect(FSRS.defaultParameters.first == 0.212)
        #expect(FSRS.defaultParameters.last == 0.1542)
        #expect(close(fsrs.retrievability(elapsedDays: 7, stability: 7), 0.9, 1e-12))
    }
}

@Suite("FSRS-6 마이그레이션")
struct MigrationTests {
    @Test("기록이 온전한 카드는 기록으로 다시 계산하고, 날짜·횟수는 그대로")
    func recomputesFromLog() {
        let doc = UUID()
        var card = makeCard(doc: doc, due: t0.addingTimeInterval(9 * day))
        card.srs = SRSState(phase: .review, due: t0.addingTimeInterval(9 * day), stability: 9.9, difficulty: 3.3,
                            reps: 2, lapses: 0, lastReview: t0)
        let log = [
            ReviewEvent(cardID: card.id, docID: doc, date: t0.addingTimeInterval(-600), rating: 3, seconds: 4),
            ReviewEvent(cardID: card.id, docID: doc, date: t0.addingTimeInterval(-300), rating: 4, seconds: 2, cram: true),
            ReviewEvent(cardID: card.id, docID: doc, date: t0, rating: 3, seconds: 3),
        ]
        let result = CardMigration.toFSRS6(cards: [card], log: log)
        #expect(result.recomputed == 1)
        #expect(result.kept == 0)
        let migrated = result.cards[0]
        // 보통 → (10분 뒤) 보통: 레퍼런스대로면 안정도 2.3065 그대로, 난이도 2.118104 → 다시 계산
        #expect(abs(migrated.srs.stability - 2.3065) < 1e-4)
        #expect(migrated.srs.due == card.srs.due)
        #expect(migrated.srs.reps == 2)
        #expect(migrated.srs.lastReview == t0)
        #expect(migrated.srs.step == nil)
    }

    @Test("기록이 모자라면 예전 값을 그대로 옮긴다")
    func keepsWhenLogIsShort() {
        var card = makeCard(due: t0)
        card.srs.reps = 5
        card.srs.stability = 12
        card.srs.difficulty = 11 // 범위 밖 값은 고친다
        let result = CardMigration.toFSRS6(cards: [card], log: [])
        #expect(result.kept == 1)
        #expect(result.cards[0].srs.stability == 12)
        #expect(result.cards[0].srs.difficulty == 10)
    }

    @Test("익히는 중 카드는 첫 단계, 새 카드는 그대로")
    func stepsForLearningCards() {
        var learning = makeCard(phase: .learning)
        learning.srs.reps = 9 // 기록 없음 → 그대로 옮김
        let fresh = makeCard(phase: .new)
        let out = CardMigration.toFSRS6(cards: [learning, fresh], log: []).cards
        #expect(out[0].srs.step == 0)
        #expect(out[1].srs == fresh.srs)
    }

    @Test("v0.7.1 library.json 을 읽어 형식 2 로 바꾼다")
    func migratesSnapshot() throws {
        let doc = UUID(), cardID = UUID()
        let json = """
        {"documents":[{"id":"\(doc.uuidString)","title":"생물","path":"/tmp/a.pdf","pageCount":3,"lastPage":0,
          "addedAt":0,"pageSeconds":{},"pageSummaries":{},"subject":"science"}],
         "cards":[{"id":"\(cardID.uuidString)","docID":"\(doc.uuidString)","page":0,"kind":"cloze","prompt":"p a","answer":"a",
          "createdAt":0,"srs":{"phase":"review","due":800000000,"stability":4,"difficulty":6,"reps":1,"lapses":0,
          "lastReview":799000000}}],
         "activity":{"2026-01-01":1},
         "reviewLog":[{"c":"\(cardID.uuidString)","d":"\(doc.uuidString)","t":799000000,"r":4,"s":3}]}
        """
        var snap = try JSONDecoder().decode(LibrarySnapshot.self, from: Data(json.utf8))
        #expect(snap.format == 1)
        #expect(snap.needsMigration)
        let report = snap.migrate()
        #expect(report.recomputed == 1)
        #expect(snap.formatVersion == LibrarySnapshot.currentFormat)
        #expect(!snap.needsMigration)
        #expect(abs(snap.cards[0].srs.stability - 8.2956) < 1e-6) // 처음에 '쉬움' → FSRS-6 첫 안정도
        #expect(snap.documents[0].subjectKind == .science)

        // 다시 저장하고 읽어도 같다
        let again = try JSONDecoder().decode(LibrarySnapshot.self, from: JSONEncoder().encode(snap))
        #expect(again == snap)
    }

    @Test("더 새 형식의 파일은 알아본다")
    func detectsNewerFormat() {
        let snap = LibrarySnapshot(formatVersion: LibrarySnapshot.currentFormat + 1)
        #expect(snap.isFromNewerApp)
        #expect(!snap.needsMigration)
    }
}
