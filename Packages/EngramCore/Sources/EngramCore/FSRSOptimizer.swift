import Foundation

/// 내 복습 기록으로 FSRS-6 매개변수 21개를 다시 맞춘다.
///
/// 방식은 py-fsrs 6.x 의 Optimizer (open-spaced-repetition/py-fsrs `fsrs/optimizer.py`, MIT) 를 따른다.
/// - Adam(학습률 0.04, β 0.9·0.999), 5바퀴, 복습 512개마다 한 걸음, 학습률은 코사인으로 줄인다.
/// - 걸음마다 매개변수를 정해진 범위로 자른다 (py-fsrs 의 LOWER/UPPER_BOUNDS_PARAMETERS).
/// - 오차는 "떠올릴 확률" 예측과 실제(다시 = 0, 나머지 = 1)의 log loss. 같은 날 다시 본 것은 기억 상태만 바꾸고 오차에는 넣지 않는다.
/// - 카드마다 앞의 64번까지만 쓴다. 바퀴마다 전체 오차를 재서 가장 낮았던 값을 고른다.
/// 다른 점:
/// - 자동 미분 대신 매개변수 21개에 대한 기울기를 함께 계산하는 이중수(dual number)로 정확한 기울기를 구한다.
/// - 기록이 적을 때 튀지 않도록 fsrs-rs (`training_v6.rs`) 처럼 시작 값 쪽으로 당기는 L2 를 더한다
///   (가중치 0.5, 매개변수별 표준편차 21개).
/// - py-fsrs 는 복습이 512개보다 적으면 맞추지 않는다. 여기서는 L2 가 있어 fsrs-rs 처럼 64개부터 맞춘다.
public enum FSRSOptimizer {
    /// 카드 한 장의 복습 한 번
    public struct Review: Sendable, Equatable {
        /// 지난 복습에서 지난 날 수 (내림). 첫 복습은 0.
        public var days: Int
        public var rating: Rating

        public init(days: Int, rating: Rating) {
            self.days = days
            self.rating = rating
        }
    }

    public struct Options: Sendable {
        public var epochs = 5
        public var batchSize = 512
        public var learningRate = 0.04
        /// 카드 순서를 섞는 씨앗 (같은 기록이면 늘 같은 결과)
        public var seed: UInt64 = 42
        public init() {}
    }

    public struct Result: Sendable, Equatable {
        public var parameters: [Double]
        /// 오차를 잰 복습 수 (하루 넘게 지나서 본 것)
        public var reviews: Int
        /// 비교할 매개변수(지금 쓰는 값)의 평균 log loss
        public var lossBefore: Double
        /// 새로 맞춘 매개변수의 평균 log loss
        public var lossAfter: Double
        /// 새 값이 내 기록을 더 잘 맞히는지
        public var improved: Bool { lossAfter < lossBefore }
    }

    public static let lowerBounds: [Double] = [
        0.001, 0.001, 0.001, 0.001, 1.0, 0.001, 0.001, 0.001, 0.0, 0.0, 0.001,
        0.001, 0.001, 0.001, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.1,
    ]
    public static let upperBounds: [Double] = [
        100, 100, 100, 100, 10.0, 4.0, 4.0, 0.75, 4.5, 0.8, 3.5,
        5.0, 0.25, 0.9, 4.0, 1.0, 6.0, 2.0, 2.0, 0.8, 0.8,
    ]
    /// fsrs-rs 의 PARAMS_STDDEV: 시작 값에서 얼마나 멀어져도 되는지
    static let stddev: [Double] = [
        6.43, 9.66, 17.58, 27.85, 0.57, 0.28, 0.6, 0.12, 0.39, 0.18, 0.33,
        0.3, 0.09, 0.16, 0.57, 0.25, 1.03, 0.31, 0.32, 0.14, 0.27,
    ]
    static let l2Weight = 0.5
    public static let maxReviewsPerCard = 64
    /// 이만큼은 하루 넘게 지나서 본 복습이 있어야 맞춘다
    public static let minimumReviews = 64

    /// 매개변수가 21개이고, 모두 유한하고, 범위 안인지
    public static func isValid(_ p: [Double]) -> Bool {
        guard p.count == 21 else { return false }
        return p.indices.allSatisfy { p[$0].isFinite && p[$0] >= lowerBounds[$0] && p[$0] <= upperBounds[$0] }
    }

    // MARK: 기록 → 학습 데이터

    /// 일정을 바꾼 복습(복습·가리기)만 카드별로 시간순으로 모은다.
    /// - 처음부터 다시 한 카드는 마지막 reps 번만 쓴다 (그 앞은 지운 기억이다).
    /// - 기록이 reps 보다 적으면(예전 버전이 오래된 기록을 지웠으면) 첫 복습을 모르니 뺀다.
    /// - 지운 카드는 몇 번 봤는지 몰라서 뺀다.
    public static func histories(cards: [Card], log: [ReviewEvent]) -> [[Review]] {
        historyEvents(cards: cards, log: log).map(reviews)
    }

    /// histories 가 쓰는 기록 그대로 (날짜가 필요한 통계가 쓴다).
    /// - Parameter limit: 카드 한 장에서 쓸 복습 수. nil 이면 다 쓴다.
    public static func historyEvents(cards: [Card], log: [ReviewEvent],
                                     limit: Int? = maxReviewsPerCard) -> [[ReviewEvent]] {
        var byCard: [UUID: [ReviewEvent]] = [:]
        for e in log where e.effectiveKind.affectsSchedule {
            byCard[e.cardID, default: []].append(e)
        }
        var out: [[ReviewEvent]] = []
        for card in cards where card.srs.reps > 0 {
            guard let events = byCard[card.id], events.count >= card.srs.reps else { continue }
            let recent = events.sorted { $0.date < $1.date }.suffix(card.srs.reps)
            let used = recent.prefix(limit ?? recent.count).filter { Rating(rawValue: $0.rating) != nil }
            if used.count >= 2 { out.append(used) }
        }
        return out
    }

    /// 시간순 기록 → 지난 복습에서 지난 날 수와 평가
    public static func reviews(_ events: [ReviewEvent]) -> [Review] {
        var history: [Review] = []
        var last: Date?
        for e in events {
            guard let rating = Rating(rawValue: e.rating) else { continue }
            let days = last.map { max(0, Int((e.date.timeIntervalSince($0) / 86_400).rounded(.down))) } ?? 0
            history.append(Review(days: days, rating: rating))
            last = e.date
        }
        return history
    }

    /// 오차를 잴 수 있는 복습 수 (첫 복습과 같은 날 복습은 빼고)
    public static func countedReviews(_ histories: [[Review]]) -> Int {
        histories.reduce(0) { $0 + $1.dropFirst().filter { $0.days >= 1 }.count }
    }

    // MARK: 오차

    /// 평균 log loss (낮을수록 잘 맞힌다). 잴 복습이 없으면 nil.
    public static func logLoss(_ histories: [[Review]], parameters: [Double]) -> Double? {
        // 기울기가 필요 없으니 보통 수로 (이중수보다 훨씬 빠르다)
        var total = 0.0, count = 0
        for h in histories {
            let (loss, n) = forward(h, parameters)
            total += loss
            count += n
        }
        return count > 0 ? total / Double(count) : nil
    }

    /// 오차 합과 매개변수별 기울기 (테스트에서 수치 미분과 맞춰 본다)
    static func lossAndGradient(_ histories: [[Review]], parameters: [Double]) -> (loss: Double, gradient: [Double], count: Int) {
        let w = params(parameters)
        var loss = Dual(0)
        var count = 0
        for h in histories {
            let (l, n) = forward(h, w)
            loss = loss + l
            count += n
        }
        return (loss.v, (0..<21).map { loss.g[$0] }, count)
    }

    /// 기록을 다 풀고 난 기억 안정도·난이도 (스케줄러와 같은 식인지 테스트에서 본다)
    static func memoryState(_ history: [Review], parameters: [Double]) -> (stability: Double, difficulty: Double) {
        var s = Dual(0), d = Dual(0)
        _ = forward(history, parameters.map { Dual($0) }, final: { s = $0; d = $1 })
        return (s.v, d.v)
    }

    /// 오차를 잰 복습마다(첫 복습 뒤, 하루 이상 지나서 본 것) 그 순간 예측한 떠올릴 확률, 기록 순서대로
    public static func predictedRecall(_ history: [Review], parameters: [Double]) -> [Double] {
        var out: [Double] = []
        _ = forward(history, parameters, observe: { out.append($0) })
        return out
    }

    // MARK: 맞추기

    /// 기본 매개변수에서 시작해 내 기록에 맞춘다. 맞출 만큼 기록이 없으면 nil.
    /// - Parameter current: 지금 쓰는 매개변수. lossBefore 는 이것으로 잰다.
    public static func fit(_ histories: [[Review]], current: [Double] = FSRS.defaultParameters,
                           options: Options = Options()) -> Result? {
        let total = countedReviews(histories)
        guard total >= minimumReviews else { return nil }
        // fsrs-rs 처럼 처음 기억(w0~w3)은 첫 복습 결과로 먼저 맞추고 거기서 시작한다
        var start = FSRS.defaultParameters
        start.replaceSubrange(0..<4, with: initialStabilities(histories))
        let before = logLoss(histories, parameters: isValid(current) ? current : start) ?? .infinity

        var w = start
        var adam = Adam(count: 21, learningRate: options.learningRate)
        let stepsPerEpoch = Int((Double(total) / Double(options.batchSize)).rounded(.up))
        let totalSteps = max(1, stepsPerEpoch * options.epochs)
        var step = 0
        var best = (parameters: start, loss: logLoss(histories, parameters: start) ?? .infinity)
        var rng = SeededGenerator(seed: options.seed)
        var order = Array(histories.indices)

        func update(_ grad: SIMD32<Double>, batch: Int) {
            var g = (0..<21).map { grad[$0] }
            // 시작 값 쪽으로 당기는 L2 (fsrs-rs: 가중치 × 묶음 크기 / 전체 크기, 여기서는 오차를 합으로 재서 묶음 크기를 한 번 더 곱한다)
            let scale = l2Weight * Double(batch) * Double(batch) / Double(total)
            for i in 0..<21 { g[i] += 2 * (w[i] - start[i]) / (stddev[i] * stddev[i]) * scale }
            let lr = options.learningRate * (1 + cos(Double.pi * Double(step) / Double(totalSteps))) / 2
            w = adam.step(w, gradient: g, learningRate: lr)
            for i in 0..<21 { w[i] = min(max(w[i], lowerBounds[i]), upperBounds[i]) }
            step += 1
        }

        for _ in 0..<options.epochs {
            order.shuffle(using: &rng)
            var grad = SIMD32<Double>.zero
            var batch = 0
            var dw = params(w)
            for i in order {
                let (loss, n) = forward(histories[i], dw)
                guard n > 0 else { continue }
                grad += loss.g
                batch += n
                if batch >= options.batchSize {
                    update(grad, batch: batch)
                    dw = params(w)
                    grad = .zero
                    batch = 0
                }
            }
            if batch > 0 { update(grad, batch: batch) }
            if let loss = logLoss(histories, parameters: w), loss < best.loss {
                best = (w, loss)
            }
        }
        return Result(parameters: best.parameters, reviews: total, lossBefore: before, lossAfter: best.loss)
    }

    /// 첫 평가별 처음 기억 안정도 (w0~w3). 첫 복습 바로 다음, 하루 넘게 지나서 본 결과만 보고
    /// 그 결과를 가장 잘 맞히는 안정도를 찾는다. 결과가 8개보다 적은 평가는 맞춘 평가들의 비율로 기본값을 늘리거나 줄이고,
    /// 마지막에 다시 ≤ 어려움 ≤ 보통 ≤ 쉬움 순서를 지킨다.
    static func initialStabilities(_ histories: [[Review]]) -> [Double] {
        let defaults = Array(FSRS.defaultParameters[0..<4])
        var samples: [[(days: Double, recalled: Bool)]] = Array(repeating: [], count: 4)
        for h in histories where h.count >= 2 && h[1].days >= 1 {
            samples[h[0].rating.rawValue - 1].append((Double(h[1].days), h[1].rating != .again))
        }
        let fsrs = FSRS()
        let lo = log(lowerBounds[0]), hi = log(upperBounds[0])
        var fitted: [Double?] = Array(repeating: nil, count: 4)
        for r in 0..<4 where samples[r].count >= 8 {
            let prior = log(defaults[r])
            // log 안정도에 대해 오차 + 기본값 쪽으로 약하게 당기는 값을 최소로 (황금분할 탐색)
            func cost(_ x: Double) -> Double {
                let s = exp(x)
                var loss = 0.0
                for sample in samples[r] {
                    let p = min(max(fsrs.retrievability(elapsedDays: sample.days, stability: s), 1e-6), 1 - 1e-6)
                    loss -= sample.recalled ? log(p) : log(1 - p)
                }
                return loss + 0.5 * (x - prior) * (x - prior)
            }
            var a = lo, b = hi
            let k = (sqrt(5.0) - 1) / 2
            var c = b - k * (b - a), d = a + k * (b - a)
            var fc = cost(c), fd = cost(d)
            for _ in 0..<80 {
                if fc < fd {
                    b = d; d = c; fd = fc
                    c = b - k * (b - a); fc = cost(c)
                } else {
                    a = c; c = d; fc = fd
                    d = a + k * (b - a); fd = cost(d)
                }
            }
            fitted[r] = exp((a + b) / 2)
        }
        let ratios = (0..<4).compactMap { r in fitted[r].map { log($0 / defaults[r]) } }
        let scale = ratios.isEmpty ? 1 : exp(ratios.reduce(0, +) / Double(ratios.count))
        var out = (0..<4).map { r in fitted[r] ?? defaults[r] * scale }
        for r in 1..<4 { out[r] = max(out[r], out[r - 1]) }
        return out.map { min(max($0, lowerBounds[0]), upperBounds[0]) }
    }

    /// 다시 맞출 때가 됐는지: 맞춘 적이 없거나, 30일이 지났거나, 기록이 두 배가 됐을 때 (Anki 권장)
    public static func shouldRefit(last: FSRSFitRecord?, reviews: Int, now: Date) -> Bool {
        guard reviews >= minimumReviews else { return false }
        guard let last else { return true }
        if now < last.date { return true }
        return now.timeIntervalSince(last.date) >= 30 * 86_400 || reviews >= 2 * max(1, last.reviews)
    }

    // MARK: FSRS-6 를 이중수로 (FSRS.swift 와 같은 식)

    private static func params(_ p: [Double]) -> [Dual] {
        p.enumerated().map { Dual(parameter: $0.element, index: $0.offset) }
    }

    /// 카드 한 장의 오차 합과 잰 복습 수. T 가 이중수면 기울기도 함께 나온다 (보통 수면 값만, 훨씬 빠르다).
    private static func forward<T: FSRSValue>(_ h: [Review], _ w: [T],
                                              final: ((T, T) -> Void)? = nil,
                                              observe: ((Double) -> Void)? = nil) -> (T, Int) {
        guard let first = h.first else { return (T(0), 0) }
        let decay: T = -w[20]
        let factor: T = T.pow(0.9, 1 / decay) - 1
        func clampS(_ s: T) -> T { s.v < FSRS.stabilityMin ? T(FSRS.stabilityMin) : s }
        func clampD(_ d: T) -> T {
            if d.v < FSRS.minDifficulty { return T(FSRS.minDifficulty) }
            if d.v > FSRS.maxDifficulty { return T(FSRS.maxDifficulty) }
            return d
        }
        func initD(_ r: Rating) -> T { w[4] - T.exp(w[5] * Double(r.rawValue - 1)) + 1 }

        var s = clampS(w[first.rating.rawValue - 1])
        var d = clampD(initD(first.rating))
        var loss = T(0)
        var count = 0
        for review in h.dropFirst() {
            let r = review.rating
            let g = Double(r.rawValue)
            if review.days < 1 {
                // 같은 날 다시 본 것: 단기 안정도
                let up: T = T.exp(w[17] * (w[18] + (g - 3)))
                var increase: T = up * T.pow(s, -w[19])
                if r != .again, increase.v < 1 { increase = T(1) }
                s = clampS(s * increase)
            } else {
                let base: T = factor * Double(review.days) / s + 1
                let R: T = T.pow(base, decay)
                observe?(R.v)
                let p: T = R.v < 1e-6 ? T(1e-6) : (R.v > 1 - 1e-6 ? T(1 - 1e-6) : R)
                let miss: T = r == .again ? T.log(1 - p) : T.log(p)
                loss = loss - miss
                count += 1
                let forget: T = T.exp((1 - R) * w[14])
                if r == .again {
                    let grow: T = T.pow(s + 1, w[13]) - 1
                    let longTerm: T = w[11] * T.pow(d, -w[12]) * grow * forget
                    let shortTerm: T = s / T.exp(w[17] * w[18])
                    s = clampS(longTerm.v < shortTerm.v ? longTerm : shortTerm)
                } else {
                    let hard: T = r == .hard ? w[15] : T(1)
                    let easy: T = r == .easy ? w[16] : T(1)
                    let spacing: T = T.exp((1 - R) * w[10]) - 1
                    let room: T = 11 - d
                    let gain: T = T.exp(w[8]) * room * T.pow(s, -w[9]) * spacing * hard * easy
                    s = clampS(s * (gain + 1))
                }
            }
            let delta: T = -(w[6] * (g - 3))
            let damped: T = d + (10 - d) * delta / 9
            let easyD: T = w[4] - T.exp(w[5] * 3) + 1
            d = clampD(w[7] * easyD + (1 - w[7]) * damped)
        }
        final?(s, d)
        return (loss, count)
    }
}

/// 맞춘 기록 (설정에 남겨 두고 화면에 보여 준다)
public struct FSRSFitRecord: Codable, Equatable, Sendable {
    public var date: Date
    /// 맞출 때 쓴 복습 수
    public var reviews: Int
    public var lossBefore: Double
    public var lossAfter: Double
    /// 새 값을 쓰기로 했는지 (예전 값보다 잘 맞힐 때만)
    public var applied: Bool

    public init(date: Date, reviews: Int, lossBefore: Double, lossAfter: Double, applied: Bool) {
        self.date = date
        self.reviews = reviews
        self.lossBefore = lossBefore
        self.lossAfter = lossAfter
        self.applied = applied
    }
}

// MARK: - 기울기 계산

/// forward 가 쓰는 수: 보통 수(Double)와 이중수(Dual)
fileprivate protocol FSRSValue {
    init(_ v: Double)
    var v: Double { get }
    static func + (a: Self, b: Self) -> Self
    static func - (a: Self, b: Self) -> Self
    static func * (a: Self, b: Self) -> Self
    static func / (a: Self, b: Self) -> Self
    static prefix func - (a: Self) -> Self
    static func + (a: Self, b: Double) -> Self
    static func - (a: Self, b: Double) -> Self
    static func - (a: Double, b: Self) -> Self
    static func * (a: Self, b: Double) -> Self
    static func * (a: Double, b: Self) -> Self
    static func / (a: Self, b: Double) -> Self
    static func / (a: Double, b: Self) -> Self
    static func exp(_ x: Self) -> Self
    static func log(_ x: Self) -> Self
    /// x^y (x > 0)
    static func pow(_ x: Self, _ y: Self) -> Self
    /// a^y (a > 0 인 상수)
    static func pow(_ a: Double, _ y: Self) -> Self
}

extension Double: FSRSValue {
    fileprivate var v: Double { self }
    fileprivate static func exp(_ x: Double) -> Double { Foundation.exp(x) }
    fileprivate static func log(_ x: Double) -> Double { Foundation.log(x) }
    fileprivate static func pow(_ x: Double, _ y: Double) -> Double { Foundation.pow(x, y) }
}

/// 값과 매개변수 21개에 대한 기울기를 함께 들고 다니는 수 (전진 방식 자동 미분).
/// 이 파일 밖에서는 보이지 않게 둔다: 연산자·함수 겹침이 다른 파일의 타입 검사를 느리게 하지 않게.
fileprivate struct Dual: FSRSValue {
    var v: Double
    var g: SIMD32<Double>

    init(_ v: Double) {
        self.v = v
        g = .zero
    }

    init(v: Double, g: SIMD32<Double>) {
        self.v = v
        self.g = g
    }

    init(parameter v: Double, index: Int) {
        self.v = v
        var g = SIMD32<Double>.zero
        g[index] = 1
        self.g = g
    }

    static func + (a: Dual, b: Dual) -> Dual { Dual(v: a.v + b.v, g: a.g + b.g) }
    static func - (a: Dual, b: Dual) -> Dual { Dual(v: a.v - b.v, g: a.g - b.g) }
    static func * (a: Dual, b: Dual) -> Dual { Dual(v: a.v * b.v, g: a.g * b.v + b.g * a.v) }
    static func / (a: Dual, b: Dual) -> Dual { Dual(v: a.v / b.v, g: (a.g * b.v - b.g * a.v) / (b.v * b.v)) }
    static prefix func - (a: Dual) -> Dual { Dual(v: -a.v, g: -a.g) }

    static func + (a: Dual, b: Double) -> Dual { Dual(v: a.v + b, g: a.g) }
    static func + (a: Double, b: Dual) -> Dual { Dual(v: a + b.v, g: b.g) }
    static func - (a: Dual, b: Double) -> Dual { Dual(v: a.v - b, g: a.g) }
    static func - (a: Double, b: Dual) -> Dual { Dual(v: a - b.v, g: -b.g) }
    static func * (a: Dual, b: Double) -> Dual { Dual(v: a.v * b, g: a.g * b) }
    static func * (a: Double, b: Dual) -> Dual { Dual(v: a * b.v, g: b.g * a) }
    static func / (a: Dual, b: Double) -> Dual { Dual(v: a.v / b, g: a.g / b) }
    static func / (a: Double, b: Dual) -> Dual { Dual(v: a / b.v, g: b.g * (-a / (b.v * b.v))) }
}

extension Dual {
    static func exp(_ x: Dual) -> Dual {
        let e = Foundation.exp(x.v)
        return Dual(v: e, g: x.g * e)
    }

    static func log(_ x: Dual) -> Dual { Dual(v: Foundation.log(x.v), g: x.g / x.v) }

    static func pow(_ x: Dual, _ y: Dual) -> Dual {
        let v = Foundation.pow(x.v, y.v)
        return Dual(v: v, g: (y.g * Foundation.log(x.v) + x.g * (y.v / x.v)) * v)
    }

    static func pow(_ a: Double, _ y: Dual) -> Dual {
        let v = Foundation.pow(a, y.v)
        return Dual(v: v, g: y.g * (v * Foundation.log(a)))
    }
}

/// Adam (torch 기본값: β1 0.9, β2 0.999, ε 1e-8)
fileprivate struct Adam {
    var m: [Double]
    var v: [Double]
    var t = 0
    let beta1 = 0.9, beta2 = 0.999, epsilon = 1e-8

    init(count: Int, learningRate: Double) {
        m = Array(repeating: 0, count: count)
        v = Array(repeating: 0, count: count)
    }

    mutating func step(_ w: [Double], gradient g: [Double], learningRate lr: Double) -> [Double] {
        t += 1
        var out = w
        let c1 = 1 - Foundation.pow(beta1, Double(t))
        let c2 = 1 - Foundation.pow(beta2, Double(t))
        for i in w.indices {
            m[i] = beta1 * m[i] + (1 - beta1) * g[i]
            v[i] = beta2 * v[i] + (1 - beta2) * g[i] * g[i]
            out[i] -= lr * (m[i] / c1) / ((v[i] / c2).squareRoot() + epsilon)
        }
        return out
    }
}
