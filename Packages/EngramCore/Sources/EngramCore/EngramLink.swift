import Foundation

/// 위젯·바로가기에서 앱을 여는 주소 (engram://…)
public enum EngramLink: Equatable, Sendable {
    /// 복습 시작 (minutes 가 있으면 그만큼만)
    case review(minutes: Int?)
    /// 두 번 이상 틀린 문제 다시 풀기
    case mistakes
    /// 오늘 화면
    case today

    public static let scheme = "engram"

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch (url.host ?? "").lowercased() {
        case "review":
            let raw = parts.queryItems?.first { $0.name == "minutes" }?.value
            let minutes = raw.flatMap(Int.init).map { min(max($0, 1), 120) }
            self = .review(minutes: minutes)
        case "mistakes":
            self = .mistakes
        case "today", "":
            self = .today
        default:
            return nil
        }
    }

    public var url: URL {
        switch self {
        case .review(let minutes):
            return URL(string: "engram://review" + (minutes.map { "?minutes=\($0)" } ?? ""))!
        case .mistakes:
            return URL(string: "engram://mistakes")!
        case .today:
            return URL(string: "engram://today")!
        }
    }
}
