import Foundation
import Testing
@testable import EngramCore

@Suite("밀린 복습 나누기")
struct ReviewLoadTests {
    var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    @Test("흔들기 범위 안에서 복습이 적은 날을 더 자주 고른다")
    func prefersLightDays() {
        // 10~14일 중 12일만 비어 있다
        let b = LoadBalancer(counts: [10: 50, 11: 50, 12: 0, 13: 50, 14: 50], now: t0, calendar: utc)
        var hits = 0
        for i in 0..<100 where b.pick(10...14, from: t0, u: Double(i) / 100) == 12 { hits += 1 }
        #expect(hits > 95)
        #expect(b.pick(7...7, from: t0, u: 0.5) == 7)
        #expect(b.pick(10...14, from: t0, u: 0.3) == b.pick(10...14, from: t0, u: 0.3))
    }

    @Test("쉬는 요일은 다른 날이 있으면 피한다")
    func restDays() {
        // t0 은 2026-03-02 월요일. 5일 뒤 토요일(7), 6일 뒤 일요일(1)
        let b = LoadBalancer(counts: [:], restWeekdays: [1, 7], now: t0, calendar: utc)
        for i in 0..<50 {
            let d = b.pick(4...7, from: t0, u: Double(i) / 50)
            #expect(d == 4 || d == 7, "\(d)일 뒤")
        }
        // 범위가 쉬는 날뿐이면 그래도 잡는다
        #expect([5, 6].contains(b.pick(5...6, from: t0, u: 0.5)))
    }

    /// 120일 동안 날마다 새 카드 20장(앞 60일)을 배우고, 떠올릴 확률대로 맞히거나 틀리며 복습한다
    func simulate(balanced: Bool) -> (loads: [Int], meanR: Double) {
        let fsrs = FSRS(learningSteps: [], relearningSteps: [])
        var rng = SeededRandom(seed: 2026)
        var states: [SRSState] = []
        var counts: [Int: Int] = [:]  // 절대 날 → 잡힌 복습
        var loads: [Int] = []
        var rSum = 0.0, rN = 0
        func dayIndex(_ date: Date) -> Int { Int((date.timeIntervalSince(t0) / day).rounded(.down)) }
        for today in 0..<120 {
            let now = t0.addingTimeInterval(Double(today) * day + 3600)
            if today < 60 {
                for _ in 0..<20 { states.append(SRSState(due: now)) }
            }
            var load = 0
            for i in states.indices where states[i].due <= now.addingTimeInterval(day - 7200) {
                let old = states[i]
                var rating = Rating.good
                if old.phase != .new {
                    counts[dayIndex(old.due), default: 0] -= 1
                    load += 1
                    let r = fsrs.retrievability(elapsedDays: Double(Int(now.timeIntervalSince(old.lastReview!) / day)),
                                                stability: old.stability)
                    rSum += r
                    rN += 1
                    if Double.random(in: 0..<1, using: &rng) >= r { rating = .again }
                }
                var pick: ((ClosedRange<Int>, Double) -> Int)? = nil
                if balanced {
                    var relative: [Int: Int] = [:]
                    for (d, n) in counts where d >= today { relative[d - today] = n }
                    let b = LoadBalancer(counts: relative, now: now, calendar: utc)
                    pick = { range, u in b.pick(range, from: now, u: u) }
                }
                states[i] = fsrs.review(old, rating, now: now, using: &rng, pickDays: pick)
                counts[dayIndex(states[i].due), default: 0] += 1
            }
            loads.append(load)
        }
        return (loads, rSum / Double(rN))
    }

    @Test("고르게 펴면 튀는 날과 날마다 오르내림이 줄고, 떠올릴 확률은 그대로다")
    func simulation() {
        let plain = simulate(balanced: false)
        let even = simulate(balanced: true)
        // 새 카드가 쏟아지는 때의 봉우리(1~2일 간격이라 옮길 수 없다)는 그대로라, 앞뒤 7일 평균보다 튀는 양을 본다
        func spike(_ loads: [Int]) -> Double {
            (33..<117).map { i -> Double in
                let around = loads[(i - 3)...(i + 3)]
                return Double(loads[i]) - Double(around.reduce(0, +)) / 7
            }.max()!
        }
        func jumps(_ loads: [Int]) -> Double {
            let d = (31..<120).map { abs(loads[$0] - loads[$0 - 1]) }
            return Double(d.reduce(0, +)) / Double(d.count)
        }
        #expect(spike(even.loads) < spike(plain.loads), "튀는 양 \(spike(plain.loads)) → \(spike(even.loads))")
        #expect(jumps(even.loads) < 0.7 * jumps(plain.loads), "오르내림 \(jumps(plain.loads)) → \(jumps(even.loads))")
        #expect(abs(even.meanR - plain.meanR) < 0.01, "떠올릴 확률 \(plain.meanR) → \(even.meanR)")
    }

    @Test("3일 넘게 쉬고 밀린 게 평소의 두 배를 넘으면 며칠에 나눈다")
    func comebackPlan() throws {
        let now = t0.addingTimeInterval(10 * 3600)
        let lastStudy = now.addingTimeInterval(-5 * day)
        #expect(Comeback.plan(dueReviews: 120, lastStudy: now.addingTimeInterval(-day), typicalDaily: 30, now: now,
                              calendar: utc) == nil)
        #expect(Comeback.plan(dueReviews: 50, lastStudy: lastStudy, typicalDaily: 30, now: now, calendar: utc) == nil)
        #expect(Comeback.plan(dueReviews: 120, lastStudy: nil, typicalDaily: 30, now: now, calendar: utc) == nil)
        let plan = try #require(Comeback.plan(dueReviews: 120, lastStudy: lastStudy, typicalDaily: 30, now: now,
                                              calendar: utc))
        #expect(plan.daysAway == 5)
        #expect(plan.days(calendar: utc) == 4)
        #expect(Comeback.todayShare(plan, dueReviews: 120, now: now, calendar: utc) == 30)
        // 오늘 몫을 하는 동안에는 줄어들고, 다 하면 0 (남은 것을 다시 나누지 않는다)
        #expect(Comeback.todayShare(plan, dueReviews: 100, doneToday: 20, now: now, calendar: utc) == 10)
        #expect(Comeback.todayShare(plan, dueReviews: 90, doneToday: 30, now: now, calendar: utc) == 0)
        // 이틀 뒤에 70장 남았으면 남은 이틀로 나눈다
        #expect(Comeback.todayShare(plan, dueReviews: 70, now: now.addingTimeInterval(2 * day), calendar: utc) == 35)
        #expect(Comeback.todayShare(plan, dueReviews: 70, now: now.addingTimeInterval(4 * day), calendar: utc) == nil)
        // 아주 많이 밀려도 7일을 넘기지 않는다
        let big = try #require(Comeback.plan(dueReviews: 2000, lastStudy: lastStudy, typicalDaily: 10, now: now,
                                             calendar: utc))
        #expect(big.days(calendar: utc) == Comeback.maxDays)
    }

    @Test("복귀 모드에서는 새 카드를 쉬고, 익히는 중인 카드와 잊었을 것 같은 카드부터 낸다")
    func comebackOrder() {
        func card(stability: Double, lastDaysAgo: Double, phase: SRSPhase = .review) -> Card {
            var c = makeCard(phase: phase)
            c.srs.stability = stability
            c.srs.lastReview = t0.addingTimeInterval(-lastDaysAgo * day)
            return c
        }
        let fresh = makeCard(phase: .new)
        let likely = card(stability: 30, lastDaysAgo: 5)
        let forgotten = card(stability: 2, lastDaysAgo: 20)
        let middle = card(stability: 5, lastDaysAgo: 6)
        let learning = card(stability: 1, lastDaysAgo: 0.01, phase: .relearning)
        let picked = DueCards.comebackSelection([fresh, likely, middle, forgotten, learning], share: 2, now: t0)
        #expect(picked.map(\.id) == [learning.id, forgotten.id, middle.id])
        // 몫을 다 해도 익히는 중인 카드는 낸다
        #expect(DueCards.comebackSelection([likely, learning], share: 0, now: t0).map(\.id) == [learning.id])
    }

    @Test("평소 하루 양은 최근 14일 중 공부한 날의 평균")
    func typicalDaily() {
        let key: (Date) -> String = { d in
            let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: d)
            return "\(c.year!)-\(c.month!)-\(c.day!)"
        }
        var activity: [String: Int] = [:]
        activity[key(t0.addingTimeInterval(-1 * day))] = 40
        activity[key(t0.addingTimeInterval(-3 * day))] = 20
        activity[key(t0.addingTimeInterval(-20 * day))] = 500
        activity[key(t0)] = 999  // 오늘은 세지 않는다
        #expect(Comeback.typicalDaily(activity: activity, now: t0, calendar: utc, key: key) == 30)
        #expect(Comeback.typicalDaily(activity: [:], now: t0, calendar: utc, key: key) == nil)
    }
}
