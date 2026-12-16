import Foundation
import SwiftUI

/// 회상 직후 스스로 매기는 평가. 이것 자체가 메타인지 훈련이 된다.
enum Rating: Int, CaseIterable, Identifiable {
    case again = 1, hard, good, easy

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .again: return "다시"
        case .hard: return "어려움"
        case .good: return "보통"
        case .easy: return "쉬움"
        }
    }

    var detail: String {
        switch self {
        case .again: return "떠오르지 않았어요"
        case .hard: return "겨우 떠올랐어요"
        case .good: return "조금 생각하니 떠올랐어요"
        case .easy: return "바로 떠올랐어요"
        }
    }

    var color: Color {
        switch self {
        case .again: return .red
        case .hard: return .orange
        case .good: return .green
        case .easy: return .blue
        }
    }

    var key: KeyEquivalent { KeyEquivalent(Character(String(rawValue))) }
}

/// FSRS-4.5 기반 간격 반복 스케줄러.
/// "잊어버리기 직전(인출 확률 90%)"에 다시 보여 주는 것이 목표 — 너무 쉬운 복습도, 이미 잊은 뒤의 복습도 비효율적이다.
enum Scheduler {
    static let w: [Double] = [
        0.4072, 1.1829, 3.1262, 15.4722, 7.2102, 0.5316, 1.0651, 0.0234, 1.616,
        0.1544, 1.0824, 1.9813, 0.0953, 0.2975, 2.2042, 0.2407, 2.9466,
    ]
    static var desiredRetention: Double { StudySettings.shared.retention }
    static let decay = -0.5
    static let factor = 19.0 / 81.0
    static let maxIntervalDays = 36500.0

    static func retrievability(elapsedDays t: Double, stability s: Double) -> Double {
        guard s > 0 else { return 0 }
        return pow(1 + factor * t / s, decay)
    }

    static func intervalDays(for stability: Double) -> Double {
        let i = stability / factor * (pow(desiredRetention, 1 / decay) - 1)
        return min(max(1, i.rounded()), maxIntervalDays)
    }

    private static func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }

    static func initStability(_ r: Rating) -> Double { max(w[r.rawValue - 1], 0.1) }

    static func initDifficulty(_ r: Rating) -> Double {
        clampD(w[4] - exp(w[5] * Double(r.rawValue - 1)) + 1)
    }

    static func nextDifficulty(_ d: Double, _ r: Rating) -> Double {
        let next = d - w[6] * Double(r.rawValue - 3)
        return clampD(w[7] * initDifficulty(.easy) + (1 - w[7]) * next)
    }

    static func recallStability(d: Double, s: Double, r: Double, rating: Rating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1
        let easyBonus = rating == .easy ? w[16] : 1
        return s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hardPenalty * easyBonus)
    }

    static func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let next = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        return max(0.1, min(next, s))
    }

    private static let day: TimeInterval = 86_400

    static func schedule(_ state: SRSState, _ rating: Rating, now: Date = Date()) -> SRSState {
        var s = state
        s.reps += 1

        switch state.phase {
        case .new:
            s.stability = initStability(rating)
            s.difficulty = initDifficulty(rating)
            switch rating {
            case .again:
                s.phase = .learning
                s.due = now.addingTimeInterval(60)
            case .hard:
                s.phase = .learning
                s.due = now.addingTimeInterval(6 * 60)
            case .good:
                s.phase = .learning
                s.due = now.addingTimeInterval(10 * 60)
            case .easy:
                s.phase = .review
                s.due = now.addingTimeInterval(intervalDays(for: s.stability) * day)
            }

        case .learning, .relearning:
            switch rating {
            case .again:
                s.due = now.addingTimeInterval(60)
                s.difficulty = nextDifficulty(state.difficulty, .again)
            case .hard:
                s.due = now.addingTimeInterval(10 * 60)
            case .good:
                s.phase = .review
                s.due = now.addingTimeInterval(intervalDays(for: s.stability) * day)
            case .easy:
                s.phase = .review
                s.stability = s.stability * 1.5
                s.due = now.addingTimeInterval(intervalDays(for: s.stability) * day)
            }

        case .review:
            let elapsed = max(0, now.timeIntervalSince(state.lastReview ?? now) / day)
            let r = retrievability(elapsedDays: elapsed, stability: state.stability)
            s.difficulty = nextDifficulty(state.difficulty, rating)
            if rating == .again {
                s.lapses += 1
                s.stability = forgetStability(d: state.difficulty, s: state.stability, r: r)
                s.phase = .relearning
                s.due = now.addingTimeInterval(10 * 60)
            } else {
                s.stability = recallStability(d: state.difficulty, s: state.stability, r: r, rating: rating)
                s.due = now.addingTimeInterval(intervalDays(for: s.stability) * day)
            }
        }

        s.lastReview = now
        return s
    }

    static func label(from now: Date, to due: Date) -> String {
        let sec = due.timeIntervalSince(now)
        if sec < 60 { return "1분 안" }
        if sec < 3600 { return "\(Int((sec / 60).rounded()))분" }
        if sec < day { return "\(Int((sec / 3600).rounded()))시간" }
        let d = Int((sec / day).rounded())
        if d < 31 { return "\(d)일" }
        if d < 365 { return "\(Int((Double(d) / 30).rounded()))개월" }
        return String(format: "%.1f년", Double(d) / 365)
    }

    static func dueLabel(_ card: Card, now: Date = Date()) -> String {
        if card.srs.phase == .new { return "새 카드" }
        if card.srs.due <= now { return "지금" }
        return label(from: now, to: card.srs.due) + " 후"
    }
}
