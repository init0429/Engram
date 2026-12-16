import Foundation

/// 회상 직후 스스로 매기는 평가. 이것 자체가 메타인지 훈련이 된다.
public enum Rating: Int, CaseIterable, Identifiable, Sendable {
    case again = 1, hard, good, easy

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .again: return "다시"
        case .hard: return "어려움"
        case .good: return "보통"
        case .easy: return "쉬움"
        }
    }

    public var detail: String {
        switch self {
        case .again: return "떠오르지 않았어요"
        case .hard: return "겨우 떠올랐어요"
        case .good: return "조금 생각하니 떠올랐어요"
        case .easy: return "바로 떠올랐어요"
        }
    }
}

/// 복습 일정 잡기. 알고리즘은 FSRS-6 (FSRS.swift).
/// "잊어버리기 직전(인출 확률 90%)"에 다시 보여 주는 것이 목표 — 너무 쉬운 복습도, 이미 잊은 뒤의 복습도 비효율적이다.
public enum Scheduler {
    public static let defaultRetention = FSRS.defaultRetention
    private static let day: TimeInterval = 86_400

    public static func fsrs(retention: Double) -> FSRS {
        FSRS(desiredRetention: retention)
    }

    /// 마지막 복습 뒤 t 일이 지났을 때 떠올릴 확률 (화면 표시용이라 소수 날 수도 받는다)
    public static func retrievability(elapsedDays t: Double, stability s: Double) -> Double {
        FSRS().retrievability(elapsedDays: t, stability: s)
    }

    public static func intervalDays(for stability: Double, retention: Double = defaultRetention) -> Double {
        Double(fsrs(retention: retention).nextIntervalDays(stability: stability))
    }

    /// 카드를 평가한 다음 일정. 간격 흔들기는 카드 ID·복습 횟수로 정해져서 미리 보기와 실제가 같다.
    public static func schedule(_ card: Card, _ rating: Rating, now: Date, retention: Double) -> SRSState {
        var rng = SeededGenerator(card: card.id, reps: card.srs.reps)
        return fsrs(retention: retention).review(card.srs, rating, now: now, using: &rng)
    }

    /// 카드 없이 상태만으로 (간격 흔들기는 무작위)
    public static func schedule(_ state: SRSState, _ rating: Rating, now: Date, retention: Double) -> SRSState {
        var rng = SystemRandomNumberGenerator()
        return fsrs(retention: retention).review(state, rating, now: now, using: &rng)
    }

    public static func label(from now: Date, to due: Date) -> String {
        let sec = due.timeIntervalSince(now)
        if sec < 60 { return "1분 안" }
        if sec < 3600 { return "\(Int((sec / 60).rounded()))분" }
        if sec < day { return "\(Int((sec / 3600).rounded()))시간" }
        let d = Int((sec / day).rounded())
        if d < 31 { return "\(d)일" }
        if d < 365 { return "\(Int((Double(d) / 30).rounded()))개월" }
        return String(format: "%.1f년", Double(d) / 365)
    }

    public static func dueLabel(_ card: Card, now: Date = Date()) -> String {
        if card.srs.phase == .new { return "새 카드" }
        if card.srs.due <= now { return "지금" }
        return label(from: now, to: card.srs.due) + " 후"
    }
}
