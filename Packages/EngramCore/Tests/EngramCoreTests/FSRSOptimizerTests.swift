import Foundation
import Testing
@testable import EngramCore

/// 정해 둔 "진짜" 매개변수로 복습을 흉내 낸다: 일정대로(조금 늦거나 이르게) 보고, 떠올릴 확률대로 맞히거나 틀린다.
func simulateHistories(truth: [Double], cards: Int, reviews: Int, seed: UInt64) -> [[FSRSOptimizer.Review]] {
    var rng = SeededRandom(seed: seed)
    let fsrs = FSRS(parameters: truth, learningSteps: [], relearningSteps: [], enableFuzz: false)
    func uniform() -> Double { Double.random(in: 0..<1, using: &rng) }
    var out: [[FSRSOptimizer.Review]] = []
    for _ in 0..<cards {
        var now = t0
        var state = SRSState(due: now)
        let u = uniform()
        let first: Rating = u < 0.15 ? .again : (u < 0.3 ? .hard : (u < 0.9 ? .good : .easy))
        state = fsrs.review(state, first, now: now, using: &rng)
        var history = [FSRSOptimizer.Review(days: 0, rating: first)]
        for _ in 1..<reviews {
            let scheduled = max(1, (state.due.timeIntervalSince(now) / day).rounded())
            // 사람처럼 일정보다 이르거나 늦게 본다 (0.3배 ~ 3배)
            let stretch: Double = exp(log(0.3) + uniform() * log(10))
            let days = max(1, Int((scheduled * stretch).rounded()))
            now = now.addingTimeInterval(Double(days) * day)
            let r = fsrs.retrievability(elapsedDays: Double(days), stability: state.stability)
            let rating: Rating
            if uniform() < r {
                let v = uniform()
                rating = v < 0.15 ? .hard : (v < 0.85 ? .good : .easy)
            } else {
                rating = .again
            }
            state = fsrs.review(state, rating, now: now, using: &rng)
            history.append(FSRSOptimizer.Review(days: days, rating: rating))
        }
        out.append(history)
    }
    return out
}

@Suite("내 기록으로 FSRS 맞추기")
struct FSRSOptimizerTests {
    typealias Review = FSRSOptimizer.Review

    /// 기본값과 꽤 다른 "진짜" 매개변수 (처음 기억이 더 오래가고, 잊는 곡선 모양도 다르다)
    static let truth: [Double] = {
        var w = FSRS.defaultParameters
        w[0] = 1.5; w[1] = 4; w[2] = 10; w[3] = 30
        w[8] = 1.4; w[20] = 0.5
        return w
    }()

    @Test("이중수로 푼 기억 상태가 실제 스케줄러와 똑같다 (같은 날 복습 포함)")
    func matchesScheduler() {
        let history: [Review] = [
            .init(days: 0, rating: .good), .init(days: 0, rating: .again), .init(days: 0, rating: .good),
            .init(days: 2, rating: .good), .init(days: 7, rating: .hard), .init(days: 0, rating: .easy),
            .init(days: 30, rating: .again), .init(days: 1, rating: .good), .init(days: 12, rating: .easy),
        ]
        for params in [FSRS.defaultParameters, Self.truth] {
            let fsrs = FSRS(parameters: params, enableFuzz: false)
            var state = SRSState(due: t0)
            var now = t0
            var rng = SeededRandom(seed: 1)
            for (i, r) in history.enumerated() {
                if i > 0 { now = now.addingTimeInterval(r.days == 0 ? 600 : Double(r.days) * day) }
                state = fsrs.review(state, r.rating, now: now, using: &rng)
            }
            let mine = FSRSOptimizer.memoryState(history, parameters: params)
            #expect(abs(mine.stability - state.stability) < 1e-9 * max(1, state.stability))
            #expect(abs(mine.difficulty - state.difficulty) < 1e-9)
        }
    }

    @Test("기울기가 수치 미분과 맞는다")
    func gradient() {
        let data = simulateHistories(truth: Self.truth, cards: 40, reviews: 8, seed: 7)
        var p = FSRS.defaultParameters
        p[7] = 0.05  // 경계에서 조금 떨어뜨린다
        let (_, grad, count) = FSRSOptimizer.lossAndGradient(data, parameters: p)
        #expect(count > 100)
        for i in 0..<21 {
            let h = max(1e-6, abs(p[i]) * 1e-6)
            var up = p, down = p
            up[i] += h
            down[i] -= h
            let lu = FSRSOptimizer.lossAndGradient(data, parameters: up).loss
            let ld = FSRSOptimizer.lossAndGradient(data, parameters: down).loss
            let numeric = (lu - ld) / (2 * h)
            #expect(abs(numeric - grad[i]) <= 1e-4 * max(1, abs(numeric)), "w\(i): \(grad[i]) vs \(numeric)")
        }
    }

    @Test("흉내 낸 기록에서 기본값보다 잘 맞히고, 처음 보는 기록에서도 낫다")
    func recovers() throws {
        let train = simulateHistories(truth: Self.truth, cards: 300, reviews: 10, seed: 11)
        let test = simulateHistories(truth: Self.truth, cards: 300, reviews: 10, seed: 12)
        let result = try #require(FSRSOptimizer.fit(train))
        #expect(result.improved)
        #expect(FSRSOptimizer.isValid(result.parameters))
        let base = try #require(FSRSOptimizer.logLoss(test, parameters: FSRS.defaultParameters))
        let fitted = try #require(FSRSOptimizer.logLoss(test, parameters: result.parameters))
        let ideal = try #require(FSRSOptimizer.logLoss(test, parameters: Self.truth))
        // 처음 보는 기록에서 기본값과 진짜 사이의 차이를 절반 넘게 좁힌다 (재 보면 300장×10번에서 80% 안팎)
        #expect(fitted < base)
        #expect(base - fitted > 0.5 * (base - ideal), "기본 \(base), 맞춤 \(fitted), 진짜 \(ideal)")
        // 처음 기억(w0~w3)이 진짜 쪽으로 움직였다
        for i in 0..<4 { #expect(result.parameters[i] > FSRS.defaultParameters[i]) }
    }

    @Test("같은 기록이면 늘 같은 결과")
    func deterministic() {
        let data = simulateHistories(truth: Self.truth, cards: 60, reviews: 6, seed: 3)
        #expect(FSRSOptimizer.fit(data) == FSRSOptimizer.fit(data))
    }

    @Test("마구잡이 기록에서도 범위 안의 유한한 값만 낸다")
    func bounded() throws {
        var rng = SeededRandom(seed: 99)
        let gaps: [Int] = [0, 1, 1, 3, 40, 400]
        var data: [[Review]] = []
        for _ in 0..<120 {
            let length: Int = Int.random(in: 2...20, using: &rng)
            var history: [Review] = []
            for i in 0..<length {
                let days: Int = i == 0 ? 0 : gaps.randomElement(using: &rng)!
                let rating: Rating = Rating.allCases.randomElement(using: &rng)!
                history.append(Review(days: days, rating: rating))
            }
            data.append(history)
        }
        let result = try #require(FSRSOptimizer.fit(data))
        #expect(FSRSOptimizer.isValid(result.parameters))
        #expect(result.lossAfter.isFinite)
        #expect(result.lossAfter <= result.lossBefore + 1e-12)
    }

    @Test("기록이 적으면 맞추지 않는다")
    func tooFew() {
        let data = simulateHistories(truth: Self.truth, cards: 10, reviews: 4, seed: 5)
        #expect(FSRSOptimizer.countedReviews(data) < FSRSOptimizer.minimumReviews)
        #expect(FSRSOptimizer.fit(data) == nil)
    }

    @Test("일정을 바꾼 복습만, 처음부터 다시 한 카드는 마지막 몇 번만, 잘린 카드는 빼고 모은다")
    func histories() {
        let doc = UUID()
        var full = makeCard(doc: doc)
        full.srs.reps = 3
        var reset = makeCard(doc: doc)
        reset.srs.reps = 2
        var cut = makeCard(doc: doc)
        cut.srs.reps = 5
        let fresh = makeCard(doc: doc, phase: .new)
        func e(_ c: Card, _ d: Double, _ r: Int, _ kind: ReviewKind = .review) -> ReviewEvent {
            ReviewEvent(cardID: c.id, docID: doc, date: t0.addingTimeInterval(d), rating: r, seconds: 3, kind: kind)
        }
        let log = [
            e(full, 0, 3), e(full, 3600, 1, .cram), e(full, 600, 1), e(full, 3 * day + 700, 3, .cover),
            e(full, 2 * day, 1, .pretest), e(full, day, 2, .coverWrite),
            e(reset, 0, 1), e(reset, day, 3), e(reset, 10 * day, 3),
            e(cut, 0, 3), e(cut, 4 * day, 3),
            e(fresh, 0, 1, .cram),
        ]
        let h = FSRSOptimizer.histories(cards: [full, reset, cut, fresh], log: log.shuffled())
        #expect(h.count == 2)
        #expect(h.contains([Review(days: 0, rating: .good), Review(days: 0, rating: .again),
                            Review(days: 3, rating: .good)]))
        #expect(h.contains([Review(days: 0, rating: .good), Review(days: 9, rating: .good)]))
        #expect(FSRSOptimizer.countedReviews(h) == 2)
    }

    @Test("한 달이 지났거나 기록이 두 배가 되면 다시 맞춘다")
    func refitPolicy() {
        let now = t0
        let last = FSRSFitRecord(date: now.addingTimeInterval(-10 * day), reviews: 500,
                                 lossBefore: 0.4, lossAfter: 0.35, applied: true)
        #expect(!FSRSOptimizer.shouldRefit(last: nil, reviews: 30, now: now))
        #expect(FSRSOptimizer.shouldRefit(last: nil, reviews: 64, now: now))
        #expect(!FSRSOptimizer.shouldRefit(last: last, reviews: 700, now: now))
        #expect(FSRSOptimizer.shouldRefit(last: last, reviews: 1000, now: now))
        #expect(FSRSOptimizer.shouldRefit(last: last, reviews: 520, now: now.addingTimeInterval(21 * day)))
        #expect(FSRSOptimizer.shouldRefit(last: last, reviews: 520, now: now.addingTimeInterval(-11 * day)))
    }

    @Test("맞지 않는 매개변수는 기본값으로 바꿔 쓴다")
    func validated() {
        #expect(Scheduler.validated(Self.truth) == Self.truth)
        #expect(Scheduler.validated([1, 2, 3]) == FSRS.defaultParameters)
        var bad = Self.truth
        bad[20] = 5
        #expect(Scheduler.validated(bad) == FSRS.defaultParameters)
        bad[20] = .nan
        #expect(Scheduler.validated(bad) == FSRS.defaultParameters)
    }
}
