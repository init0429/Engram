import Foundation

/// 안내를 얼마나 보여 줄지.
///
/// 처음 배우는 사람에게 도움이 되는 안내가 이미 익숙한 사람에게는 군더더기가 돼서 오히려 방해가 된다
/// (전문성 역전 효과, Kalyuga 2007). 그래서 간격 복습 경험과 이 앱에서 쌓은 복습 수에 따라 안내를 줄여 간다.
/// 문턱 값은 연구에서 나온 수가 아니라 어림값이다 — 하루 30장이면 열흘, 50일쯤에 한 단계씩 줄어든다.
public enum GuidanceLevel: Int, Comparable, Sendable, CaseIterable {
    /// 과목 단계 표시, 칠하기 코치, 단축키 안내까지 모두
    case full
    /// 단계 표시와 코치는 남기고 단축키 안내는 뺀다
    case light
    /// 꼭 필요한 알림만 (오류, 기록 확인)
    case minimal

    public static func < (a: GuidanceLevel, b: GuidanceLevel) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .full: return "자세히"
        case .light: return "조금"
        case .minimal: return "꼭 필요한 것만"
        }
    }
}

public enum Guidance {
    /// 이만큼 복습하면 한 단계 줄인다
    public static let lightAfter = 300
    public static let minimalAfter = 1500
    /// 단축키 안내는 이 앱에서만 배우는 것이라 경험과 상관없이 이 앱 복습 수로만 줄인다
    public static let keyHintsUntil = 100

    /// 간격 복습을 써 본 만큼 이미 쌓인 것으로 친다
    public static func head(_ experience: StudyProfile.Experience?) -> Int {
        switch experience ?? .beginner {
        case .beginner: return 0
        case .tried: return lightAfter
        case .regular: return 800
        }
    }

    public static func level(experience: StudyProfile.Experience?, reviews: Int) -> GuidanceLevel {
        let n = max(0, reviews) + head(experience)
        if n >= minimalAfter { return .minimal }
        if n >= lightAfter { return .light }
        return .full
    }

    /// '스페이스를 누르세요' 같은 단축키 안내
    public static func showsKeyHints(reviews: Int, level: GuidanceLevel) -> Bool {
        level == .full || reviews < keyHintsUntil
    }

    /// 과목별 복습 단계 표시 (방법 고르기 → 직접 풀기 → …)
    public static func showsStageTrail(_ level: GuidanceLevel) -> Bool { level < .minimal }

    /// 빈칸이 길다·너무 많이 칠했다 같은 공부 방법 코치
    public static func showsStrategyCoach(_ level: GuidanceLevel) -> Bool { level < .minimal }
}
