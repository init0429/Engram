import Foundation
import Testing
@testable import EngramCore

@Suite("기록으로 일정 다시 풀기")
struct ScheduleReplayTests {
    let retention = FSRS.defaultRetention

    func event(_ card: Card, _ at: Date, _ rating: Rating = .good, kind: ReviewKind = .review) -> ReviewEvent {
        ReviewEvent(cardID: card.id, docID: card.docID, date: at, rating: rating.rawValue, seconds: 5, kind: kind)
    }

    /// 한 기기에서 차례로 복습한 결과
    func sequential(_ card: Card, _ steps: [(Date, Rating)]) -> Card {
        var c = card
        for (at, rating) in steps { c.srs = Scheduler.schedule(c, rating, now: at, retention: retention) }
        return c
    }

    @Test("기록과 일정의 복습 수가 같으면 그대로 둔다 (부하 분산으로 고른 날도 그대로)")
    func unchangedWhenApplied() {
        var card = sequential(makeCard(phase: .new), [(t0, .good)])
        card.srs.due = card.srs.due.addingTimeInterval(day)   // 부하 분산이 하루 미룬 셈
        let out = ScheduleReplay.reconcile(card, events: [event(card, t0)], retention: retention)
        #expect(out == card)
    }

    @Test("같은 때 두 기기에서 복습했으면 처음부터 풀어 차례로 한 것과 같아진다")
    func concurrentReplaysFromStart() {
        let base = makeCard(phase: .new)
        let fromIPad = sequential(base, [(t0 + 200, .again)])   // 나중에 고쳐서 이긴 쪽
        let log = [event(base, t0 + 100, .good), event(base, t0 + 200, .again)]
        let out = ScheduleReplay.reconcile(fromIPad, events: log, retention: retention)
        #expect(out.srs.reps == 2)
        #expect(out.srs == sequential(base, [(t0 + 100, .good), (t0 + 200, .again)]).srs)
    }

    @Test("마지막 복습까지 다 들어 있으면 그 뒤 기록만 이어서 푼다")
    func continuesFromState() {
        var card = sequential(makeCard(phase: .new), [(t0, .good)])
        card.srs.stability = 40   // 처음부터 풀면 나올 수 없는 값
        let log = [event(card, t0), event(card, t0 + 3 * day, .hard)]
        let out = ScheduleReplay.reconcile(card, events: log, retention: retention)
        #expect(out.srs.reps == 2)
        #expect(out.srs == Scheduler.schedule(card, .hard, now: t0 + 3 * day, retention: retention))
    }

    @Test("일정에 들지 않는 기록, 잘린 기록, 초기화 전 기록은 세지 않는다")
    func filters() {
        let card = makeCard(phase: .review)   // 복습 1번, 기록 없음 (예전에 잘린 셈)
        let cram = [event(card, t0, kind: .cram), event(card, t0 + 10, kind: .pretest), event(card, t0 + 20, kind: .coverWrite)]
        #expect(ScheduleReplay.reconcile(card, events: cram, retention: retention) == card)

        var reset = makeCard(phase: .new)
        reset.resetAt = t0 + 100
        let old = [event(reset, t0), event(reset, t0 + 50)]
        #expect(ScheduleReplay.reconcile(reset, events: old, retention: retention) == reset)
        // 초기화 뒤에 다른 기기에서 한 복습은 들어간다
        let out = ScheduleReplay.reconcile(reset, events: old + [event(reset, t0 + 200)], retention: retention)
        #expect(out.srs.reps == 1)
        #expect(out.srs.lastReview == t0 + 200)
    }

    @Test("예전에 처음부터 다시 한 카드는 지금 일정을 기준으로 적고, 몇 번 해도 같다")
    func baselineForLegacyReset() {
        let base = makeCard(phase: .new)
        // 세 번 복습하고 초기화한 뒤 한 번 더 복습했다 (초기화한 때는 적혀 있지 않다)
        let after = sequential(base, [(t0 + 10 * day, .good)])
        let log = [event(base, t0), event(base, t0 + day), event(base, t0 + 2 * day), event(base, t0 + 10 * day)]
        let first = ScheduleReplay.baseline(cards: [after], log: log)
        #expect(first.marked == 1)
        #expect(first.cards[0].resetAt == t0 + 2 * day)
        #expect(ScheduleReplay.reconcile(first.cards[0], events: log, retention: retention) == first.cards[0])
        let again = ScheduleReplay.baseline(cards: first.cards, log: log)
        #expect(again.marked == 0)
        #expect(again.cards == first.cards)
    }
}
