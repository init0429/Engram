import Foundation

/// FSRS-6 간격 반복 알고리즘.
///
/// 공식 레퍼런스 구현 py-fsrs 6.3.4 (open-spaced-repetition/py-fsrs, MIT License) 의
/// `fsrs/scheduler.py` 를 그대로 옮겼다. 기본 매개변수 21개, 익히는 단계(1분·10분),
/// 다시 익히는 단계(10분), 같은 날 복습의 단기 안정도, 간격 흔들기(fuzz)까지 같다.
/// 다른 점: 흔들기 난수를 밖에서 넘겨받아 같은 카드·같은 횟수면 늘 같은 간격이 나오게 할 수 있다.
public struct FSRS: Sendable, Equatable {
    public static let defaultParameters: [Double] = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
        1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
    ]
    public static let defaultRetention = 0.9
    public static let stabilityMin = 0.001
    public static let minDifficulty = 1.0
    public static let maxDifficulty = 10.0

    public var parameters: [Double]
    /// 목표 기억률: 카드가 다시 나올 때 떠올릴 확률
    public var desiredRetention: Double
    /// 새 카드를 익히는 단계 (초)
    public var learningSteps: [TimeInterval]
    /// 잊은 카드를 다시 익히는 단계 (초)
    public var relearningSteps: [TimeInterval]
    /// 가장 긴 간격 (일)
    public var maximumInterval: Int
    /// 같은 날 만든 카드들이 같은 날 몰려 나오지 않게 간격을 조금 흔든다
    public var enableFuzz: Bool

    public init(parameters: [Double] = FSRS.defaultParameters, desiredRetention: Double = FSRS.defaultRetention,
                learningSteps: [TimeInterval] = [60, 600], relearningSteps: [TimeInterval] = [600],
                maximumInterval: Int = 36_500, enableFuzz: Bool = true) {
        precondition(parameters.count == 21, "FSRS-6 매개변수는 21개")
        self.parameters = parameters
        self.desiredRetention = desiredRetention
        self.learningSteps = learningSteps
        self.relearningSteps = relearningSteps
        self.maximumInterval = maximumInterval
        self.enableFuzz = enableFuzz
    }

    private var w: [Double] { parameters }

    /// 잊어버리는 곡선의 기울기 (음수)
    public var decay: Double { -w[20] }
    /// 기억 안정도만큼 지났을 때 떠올릴 확률이 90% 가 되게 맞추는 값
    public var factor: Double { pow(0.9, 1 / decay) - 1 }

    // MARK: 잊어버리는 곡선

    /// 마지막 복습 뒤 elapsedDays 일이 지났을 때 떠올릴 확률
    public func retrievability(elapsedDays t: Double, stability s: Double) -> Double {
        guard s > 0 else { return 0 }
        return pow(1 + factor * max(0, t) / s, decay)
    }

    /// 기억 안정도 s 인 카드를 목표 기억률에서 다시 보이는 간격 (일, 반올림)
    public func nextIntervalDays(stability s: Double) -> Int {
        let raw = s / factor * (pow(desiredRetention, 1 / decay) - 1)
        guard raw.isFinite else { return maximumInterval }
        let days = Int(raw.rounded(.toNearestOrEven))
        return min(max(days, 1), maximumInterval)
    }

    // MARK: 기억 상태

    private func clampD(_ d: Double) -> Double { min(max(d, FSRS.minDifficulty), FSRS.maxDifficulty) }
    private func clampS(_ s: Double) -> Double { max(s, FSRS.stabilityMin) }

    public func initialStability(_ r: Rating) -> Double { clampS(w[r.rawValue - 1]) }

    public func initialDifficulty(_ r: Rating, clamp: Bool = true) -> Double {
        let d = w[4] - exp(w[5] * Double(r.rawValue - 1)) + 1
        return clamp ? clampD(d) : d
    }

    /// 같은 날 다시 본 카드의 기억 안정도
    func shortTermStability(_ s: Double, _ r: Rating) -> Double {
        var increase = exp(w[17] * (Double(r.rawValue) - 3 + w[18])) * pow(s, -w[19])
        if r != .again { increase = max(increase, 1) }
        return clampS(s * increase)
    }

    func nextDifficulty(_ d: Double, _ r: Rating) -> Double {
        let delta = -(w[6] * (Double(r.rawValue) - 3))
        let damped = d + (10 - d) * delta / 9
        let reverted = w[7] * initialDifficulty(.easy, clamp: false) + (1 - w[7]) * damped
        return clampD(reverted)
    }

    func nextStability(d: Double, s: Double, r: Double, rating: Rating) -> Double {
        let next = rating == .again ? forgetStability(d: d, s: s, r: r) : recallStability(d: d, s: s, r: r, rating: rating)
        return clampS(next)
    }

    func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let longTerm = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - r) * w[14])
        let shortTerm = s / exp(w[17] * w[18])
        return min(longTerm, shortTerm)
    }

    func recallStability(d: Double, s: Double, r: Double, rating: Rating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1
        let easyBonus = rating == .easy ? w[16] : 1
        return s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - r) * w[10]) - 1) * hardPenalty * easyBonus)
    }

    // MARK: 간격 흔들기

    /// 흔든 간격이 나올 수 있는 범위 (일). 2일 이하는 흔들지 않는다.
    public func fuzzRange(days: Int) -> ClosedRange<Int> {
        guard Double(days) >= 2.5 else { return days...days }
        let ranges: [(start: Double, end: Double, factor: Double)] = [
            (2.5, 7, 0.15), (7, 20, 0.1), (20, .infinity, 0.05),
        ]
        var delta = 1.0
        for range in ranges {
            delta += range.factor * max(min(Double(days), range.end) - range.start, 0)
        }
        var lo = Int((Double(days) - delta).rounded(.toNearestOrEven))
        var hi = Int((Double(days) + delta).rounded(.toNearestOrEven))
        lo = max(2, lo)
        hi = min(hi, maximumInterval)
        lo = min(lo, hi)
        return lo...hi
    }

    func fuzzed<G: RandomNumberGenerator>(days: Int, using rng: inout G) -> Int {
        let range = fuzzRange(days: days)
        guard range.lowerBound < range.upperBound else { return days }
        let span = Double(range.upperBound - range.lowerBound + 1)
        let value = Double.random(in: 0..<1, using: &rng) * span + Double(range.lowerBound)
        return min(Int(value.rounded(.down)), maximumInterval)
    }

    // MARK: 복습 한 번

    private static let day: TimeInterval = 86_400

    /// 카드를 rating 으로 평가한 다음 상태. reps 는 1 늘고, 복습 단계에서 잊으면 lapses 도 1 는다.
    /// - Parameter pickDays: 흔들기 범위(일)와 0..<1 난수를 받아 날을 고른다 (날마다 복습 양을 고르게 펼 때).
    ///   없으면 범위 안에서 고르게 흔든다 (py-fsrs 와 같다).
    public func review<G: RandomNumberGenerator>(_ state: SRSState, _ rating: Rating, now: Date,
                                                 using rng: inout G,
                                                 pickDays: ((ClosedRange<Int>, Double) -> Int)? = nil) -> SRSState {
        var s = state
        s.reps += 1

        // 마지막 복습 뒤 지난 날 수 (소수점 아래는 버린다)
        let daysSince: Int? = state.lastReview.map { Int((now.timeIntervalSince($0) / FSRS.day).rounded(.down)) }
        // 레퍼런스처럼 경과일은 정수 날 수로 쓰고, 마지막 복습이 없으면 0
        func currentR() -> Double {
            guard let days = daysSince else { return 0 }
            return retrievability(elapsedDays: Double(max(0, days)), stability: state.stability)
        }
        func updateMemory(difficultyToo: Bool) {
            if let days = daysSince, days < 1 {
                s.stability = shortTermStability(state.stability, rating)
            } else {
                s.stability = nextStability(d: state.difficulty, s: state.stability, r: currentR(), rating: rating)
            }
            if difficultyToo { s.difficulty = nextDifficulty(state.difficulty, rating) }
        }

        var interval: TimeInterval
        var intervalDays: Int? = nil

        switch state.phase {
        case .new, .learning:
            let step = state.phase == .new ? 0 : (state.step ?? 0)
            if state.phase == .new || state.stability <= 0 {
                s.stability = initialStability(rating)
                s.difficulty = initialDifficulty(rating)
            } else {
                updateMemory(difficultyToo: true)
            }
            (interval, intervalDays) = stepInterval(steps: learningSteps, step: step, rating: rating, into: &s,
                                                    stepPhase: .learning)

        case .review:
            updateMemory(difficultyToo: true)
            if rating == .again {
                s.lapses += 1
                if relearningSteps.isEmpty {
                    intervalDays = nextIntervalDays(stability: s.stability)
                    interval = Double(intervalDays ?? 1) * FSRS.day
                } else {
                    s.phase = .relearning
                    s.step = 0
                    interval = relearningSteps[0]
                }
            } else {
                s.phase = .review
                s.step = nil
                intervalDays = nextIntervalDays(stability: s.stability)
                interval = Double(intervalDays ?? 1) * FSRS.day
            }

        case .relearning:
            updateMemory(difficultyToo: true)
            (interval, intervalDays) = stepInterval(steps: relearningSteps, step: state.step ?? 0, rating: rating,
                                                    into: &s, stepPhase: .relearning)
        }

        if enableFuzz, s.phase == .review, let days = intervalDays {
            if let pickDays {
                let range = fuzzRange(days: days)
                let u = Double.random(in: 0..<1, using: &rng)
                let picked = min(max(pickDays(range, u), range.lowerBound), range.upperBound)
                interval = Double(picked) * FSRS.day
            } else {
                interval = Double(fuzzed(days: days, using: &rng)) * FSRS.day
            }
        }
        s.due = now.addingTimeInterval(interval)
        s.lastReview = now
        return s
    }

    /// 익히는 단계(또는 다시 익히는 단계)에서 다음 간격. 마지막 단계를 넘기면 복습 단계로.
    private func stepInterval(steps: [TimeInterval], step: Int, rating: Rating, into s: inout SRSState,
                              stepPhase: SRSPhase) -> (TimeInterval, Int?) {
        func graduate() -> (TimeInterval, Int?) {
            s.phase = .review
            s.step = nil
            let days = nextIntervalDays(stability: s.stability)
            return (Double(days) * FSRS.day, days)
        }
        if steps.isEmpty || (step >= steps.count && rating != .again) {
            return graduate()
        }
        s.phase = stepPhase
        switch rating {
        case .again:
            s.step = 0
            return (steps[0], nil)
        case .hard:
            s.step = step
            if step == 0 && steps.count == 1 { return (steps[0] * 1.5, nil) }
            if step == 0 && steps.count >= 2 { return ((steps[0] + steps[1]) / 2, nil) }
            return (steps[min(step, steps.count - 1)], nil)
        case .good:
            if step + 1 == steps.count { return graduate() }
            s.step = step + 1
            return (steps[min(step + 1, steps.count - 1)], nil)
        case .easy:
            return graduate()
        }
    }
}

/// 늘 같은 순서로 나오는 난수 (SplitMix64). 카드 ID 와 복습 횟수로 씨앗을 만들어
/// 버튼에 미리 보이는 간격과 실제로 잡히는 간격이 같게 한다.
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public init(card: UUID, reps: Int) {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        withUnsafeBytes(of: card.uuid) { bytes in
            for b in bytes {
                h ^= UInt64(b)
                h = h &* 0x0000_0100_0000_01B3
            }
        }
        self.init(seed: h ^ UInt64(truncatingIfNeeded: reps))
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
