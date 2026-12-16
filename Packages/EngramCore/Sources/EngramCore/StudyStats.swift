import Foundation

/// 나를 아는 통계 (v0.10): 실제로 얼마나 기억하는지, 내 느낌이 얼마나 맞는지.
/// 화면은 숫자만 받아 그린다. 계산은 모두 여기서 하고 테스트한다.
public enum StudyStats {

    // MARK: - 실제 기억률

    public struct Retention: Equatable, Sendable {
        /// 하루 이상 지나서 다시 본 복습 수 (첫 복습과 같은 날 다시 본 것은 뺀다)
        public var reviews: Int
        /// 그중 떠올린 것 (다시 가 아닌 것)
        public var recalled: Int
        /// 그 순간 FSRS 가 예측한 떠올릴 확률의 합
        public var predictedSum: Double

        public init(reviews: Int = 0, recalled: Int = 0, predictedSum: Double = 0) {
            self.reviews = reviews
            self.recalled = recalled
            self.predictedSum = predictedSum
        }

        /// 실제로 떠올린 비율
        public var actual: Double? { reviews > 0 ? Double(recalled) / Double(reviews) : nil }
        /// FSRS 가 예상한 평균 비율. 제때 복습하면 목표 기억률 가까이, 늦게 하면 그보다 낮다.
        public var predicted: Double? { reviews > 0 ? predictedSum / Double(reviews) : nil }
        /// 실제 비율의 95% 구간 (Wilson). 기록이 적을수록 넓다.
        public var interval: ClosedRange<Double>? { StudyStats.wilson(recalled, of: reviews) }
    }

    /// 일정을 바꾼 복습을 카드별로 다시 풀면서, 그때마다 예측한 확률과 실제 결과를 모은다.
    /// - Parameters:
    ///   - cards: 통계에 넣을 카드 (튜토리얼 연습 카드는 빼고 준다)
    ///   - since: 이 시각 이후 복습만 센다. 기억 상태는 그 앞 기록부터 풀어서 구한다.
    public static func retention(cards: [Card], log: [ReviewEvent], parameters: [Double],
                                 since: Date? = nil) -> Retention {
        var out = Retention()
        for events in FSRSOptimizer.historyEvents(cards: cards, log: log, limit: nil) {
            let reviews = FSRSOptimizer.reviews(events)
            let predicted = FSRSOptimizer.predictedRecall(reviews, parameters: parameters)
            var k = 0
            for i in 1..<reviews.count where reviews[i].days >= 1 {
                defer { k += 1 }
                guard k < predicted.count else { break }
                if let since, events[i].date < since { continue }
                out.reviews += 1
                if reviews[i].rating != .again { out.recalled += 1 }
                out.predictedSum += predicted[k]
            }
        }
        return out
    }

    /// 두 값이 얼마나 가까운지
    public enum Comparison: Equatable, Sendable {
        /// 3%p 안이거나 기록이 흔들리는 범위 안
        case close
        /// 기대보다 낮다
        case lower
        /// 기대보다 높다
        case higher
    }

    /// 이만큼은 있어야 비교를 말한다
    public static let minimumReviews = 30
    /// 이만큼 차이는 같다고 본다 (1.0 완료 기준: 목표 ±3%)
    public static let tolerance = 0.03

    /// 실제 기억률을 기대값(목표나 FSRS 예측)과 견준다. 기록이 적으면 nil.
    public static func compare(_ r: Retention, to expected: Double) -> Comparison? {
        guard r.reviews >= minimumReviews, let actual = r.actual else { return nil }
        if abs(actual - expected) <= tolerance { return .close }
        if let range = r.interval, range.contains(expected) { return .close }
        return actual < expected ? .lower : .higher
    }

    /// Wilson 점수 구간 (95%)
    public static func wilson(_ successes: Int, of n: Int, z: Double = 1.96) -> ClosedRange<Double>? {
        guard n > 0 else { return nil }
        let p = Double(successes) / Double(n)
        let nn = Double(n)
        let denom = 1 + z * z / nn
        let center = (p + z * z / (2 * nn)) / denom
        let half = z * (p * (1 - p) / nn + z * z / (4 * nn * nn)).squareRoot() / denom
        return max(0, center - half)...min(1, center + half)
    }

    // MARK: - 확신도 보정

    public struct ConfidenceRow: Equatable, Sendable {
        public var confidence: Confidence
        public var count: Int
        public var correct: Int

        public init(confidence: Confidence, count: Int = 0, correct: Int = 0) {
            self.confidence = confidence
            self.count = count
            self.correct = correct
        }

        public var rate: Double? { count > 0 ? Double(correct) / Double(count) : nil }
    }

    public struct Calibration: Equatable, Sendable {
        /// 확실해요 · 아마도 · 모르겠어요 순서
        public var rows: [ConfidenceRow]
        /// 확신도로 맞고 틀림을 얼마나 가리는지 (Goodman–Kruskal 감마, −1…1).
        /// 1 이면 확신한 것은 늘 맞고 모른다 한 것은 늘 틀렸다. 0 이면 확신도가 아무것도 알려 주지 못한다.
        /// 확신도가 다르고 맞고 틀림도 다른 짝이 없으면 nil.
        public var gamma: Double?

        public var total: Int { rows.reduce(0) { $0 + $1.count } }
        /// 확신했는데 틀린 수
        public var confidentMisses: Int {
            rows.first { $0.confidence == .sure }.map { $0.count - $0.correct } ?? 0
        }
        public func row(_ c: Confidence) -> ConfidenceRow {
            rows.first { $0.confidence == c } ?? ConfidenceRow(confidence: c)
        }
    }

    /// 확신도를 고른 기록에서 확신도별로 실제로 맞힌 비율
    public static func calibration(log: [ReviewEvent], since: Date? = nil) -> Calibration {
        var rows = Confidence.allCases.map { ConfidenceRow(confidence: $0) }
        for e in log {
            guard let c = e.confidence, let i = rows.firstIndex(where: { $0.confidence == c }) else { continue }
            if let since, e.date < since { continue }
            rows[i].count += 1
            if e.rating != Rating.again.rawValue { rows[i].correct += 1 }
        }
        return Calibration(rows: rows, gamma: gamma(rows))
    }

    /// 확신도 높은 쪽(확실해요)부터 점수를 매겨, 맞힌 것·틀린 것의 짝이 순서대로인지 센다
    static func gamma(_ rows: [ConfidenceRow]) -> Double? {
        func level(_ c: Confidence) -> Int {
            switch c {
            case .sure: return 3
            case .maybe: return 2
            case .unsure: return 1
            }
        }
        var concordant = 0.0, discordant = 0.0
        for a in rows {
            for b in rows where level(a.confidence) > level(b.confidence) {
                // a 가 더 확신한 쪽. a 가 맞고 b 가 틀렸으면 순서대로, 거꾸로면 어긋남.
                concordant += Double(a.correct) * Double(b.count - b.correct)
                discordant += Double(a.count - a.correct) * Double(b.correct)
            }
        }
        let pairs = concordant + discordant
        return pairs > 0 ? (concordant - discordant) / pairs : nil
    }

    // MARK: - 다음 복습 예상

    /// 다음 복습 때 몇 장을 다시 보는지 결과로 셀 기록 종류 (먼저 떠올리기는 배우기 전이라 뺀다)
    static func countsAsRecall(_ kind: ReviewKind) -> Bool {
        kind == .review || kind == .cover || kind == .cram
    }

    /// 이만큼 지나면 다시 본 카드만으로 결과를 정한다
    public static let settleDays = 14

    public struct PredictionOutcome: Equatable, Sendable, Identifiable {
        public var prediction: RecallPrediction
        /// 다음 날 이후 다시 본 카드 수
        public var checked: Int
        /// 그중 떠올린 수
        public var recalled: Int
        /// 결과가 정해졌는지: 모든 카드를 다시 봤거나, 2주가 지나 한 장이라도 봤으면
        public var settled: Bool

        public var id: UUID { prediction.id }
        public var actual: Double? { checked > 0 ? Double(recalled) / Double(checked) : nil }
        /// 예상 − 실제. 양수면 높게 예상했다.
        public var gap: Double? { actual.map { prediction.predicted - $0 } }
    }

    /// 예상마다, 그 카드들을 예상한 날 다음 날 이후 처음 다시 봤을 때 떠올렸는지 센다
    public static func outcomes(_ predictions: [RecallPrediction], log: [ReviewEvent], now: Date,
                                calendar: Calendar = .current) -> [PredictionOutcome] {
        let wanted = Set(predictions.flatMap(\.cardIDs))
        var byCard: [UUID: [ReviewEvent]] = [:]
        for e in log where wanted.contains(e.cardID) && countsAsRecall(e.effectiveKind) {
            byCard[e.cardID, default: []].append(e)
        }
        for k in byCard.keys { byCard[k]?.sort { $0.date < $1.date } }

        return predictions.map { p in
            let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: p.date)) ?? p.date
            var checked = 0, recalled = 0
            for id in Set(p.cardIDs) {
                guard let first = byCard[id]?.first(where: { $0.date >= nextDay }) else { continue }
                checked += 1
                if first.rating != Rating.again.rawValue { recalled += 1 }
            }
            let old = now.timeIntervalSince(p.date) >= Double(settleDays) * 86_400
            let settled = checked > 0 && (checked == Set(p.cardIDs).count || old)
            return PredictionOutcome(prediction: p, checked: checked, recalled: recalled, settled: settled)
        }
    }

    /// 결과가 정해진 예상들의 평균 (예상 − 실제). 양수면 대체로 높게 예상한다. 없으면 nil.
    public static func predictionBias(_ outcomes: [PredictionOutcome]) -> Double? {
        let gaps = outcomes.filter(\.settled).compactMap(\.gap)
        return gaps.isEmpty ? nil : gaps.reduce(0, +) / Double(gaps.count)
    }

    /// 읽기를 마칠 때 물어볼 만한지: 새로 만든 카드가 이만큼은 있어야 한다
    public static let minimumPredictionCards = 3

    /// 읽기를 마칠 때 물어볼 만한지
    /// - Parameters:
    ///   - newCards: 이번에 읽으면서 만든 카드 수
    ///   - lastAsked: 이 문서에서 마지막으로 물은 때
    public static func shouldAskPrediction(newCards: Int, lastAsked: Date?, now: Date,
                                           calendar: Calendar = .current) -> Bool {
        guard newCards >= minimumPredictionCards else { return false }
        if let lastAsked, calendar.isDate(lastAsked, inSameDayAs: now) { return false }
        return true
    }
}

/// 읽기를 마칠 때 적어 둔 "다음 복습 때 이만큼 떠올릴 것 같다"
public struct RecallPrediction: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var docID: UUID
    public var date: Date
    /// 이번에 읽으면서 만든 카드
    public var cardIDs: [UUID]
    /// 떠올릴 것 같은 비율 (0…1)
    public var predicted: Double

    public init(id: UUID = UUID(), docID: UUID, date: Date, cardIDs: [UUID], predicted: Double) {
        self.id = id
        self.docID = docID
        self.date = date
        self.cardIDs = cardIDs
        self.predicted = min(max(predicted, 0), 1)
    }
}
