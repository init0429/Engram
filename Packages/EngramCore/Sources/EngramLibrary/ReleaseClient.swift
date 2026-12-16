import Foundation
import EngramCore

/// GitHub Releases 에서 가장 새 정식 릴리스를 읽는다 (초안·미리 보기 릴리스는 GitHub 가 빼고 준다).
/// 로그인 없이 공개 API 를 부른다. 보내는 것은 앱 이름과 버전(User-Agent)뿐이다.
public struct ReleaseClient: Sendable {
    public enum Failure: Error, Equatable {
        case network(String)
        /// GitHub 가 요청을 받지 않았다 (한 시간에 60번 넘게 불렀을 때 등)
        case status(Int)
        case unreadable
    }

    /// "owner/repo"
    public var repository: String
    public var appVersion: String
    public var session: URLSession

    public init(repository: String, appVersion: String, session: URLSession = .shared) {
        self.repository = repository
        self.appVersion = appVersion
        self.session = session
    }

    /// Info.plist 의 `EngramReleasesRepo` (없으면 새 버전을 확인하지 않는다)
    public static var configuredRepository: String? {
        let repo = (Bundle.main.object(forInfoDictionaryKey: "EngramReleasesRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return repo.contains("/") ? repo : nil
    }

    var latestURL: URL { URL(string: "https://api.github.com/repos/\(repository)/releases/latest")! }

    /// 가장 새 릴리스. 아직 하나도 없으면 nil.
    public func latest() async throws -> ReleaseInfo? {
        var request = URLRequest(url: latestURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Engram/\(appVersion)", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.network(error.localizedDescription)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard (200..<300).contains(code) else { throw Failure.status(code) }
        do {
            return try JSONDecoder().decode(ReleaseInfo.self, from: data)
        } catch {
            throw Failure.unreadable
        }
    }
}
