import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// GitHub 대신 정해 둔 상태 코드와 본문을 돌려준다 (나이스 테스트의 StubProtocol 과 따로 둔다)
final class ReleaseStubProtocol: URLProtocol, @unchecked Sendable {
    enum Reply { case http(Int, Data), offline }
    nonisolated(unsafe) static var reply: Reply = .offline
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        ReleaseStubProtocol.requests.append(request)
        switch ReleaseStubProtocol.reply {
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        case .http(let code, let data):
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil,
                                                                  headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

@Suite("GitHub 릴리스 확인", .serialized)
struct ReleaseClientTests {
    let client: ReleaseClient = {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [ReleaseStubProtocol.self]
        return ReleaseClient(repository: "o/r", appVersion: "0.9.0", session: URLSession(configuration: c))
    }()

    @Test("가장 새 릴리스를 읽고, 앱 버전만 실어 보낸다")
    func latest() async throws {
        ReleaseStubProtocol.requests = []
        ReleaseStubProtocol.reply = .http(200, Data("""
        {"tag_name": "v0.10.0", "html_url": "https://github.com/o/r/releases/tag/v0.10.0",
         "draft": false, "prerelease": false, "assets": []}
        """.utf8))
        let release = try #require(try await client.latest())
        #expect(release.version == AppVersion("0.10.0"))
        let request = try #require(ReleaseStubProtocol.requests.last)
        #expect(request.url?.absoluteString == "https://api.github.com/repos/o/r/releases/latest")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Engram/0.9.0")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.httpBody == nil)
    }

    @Test("릴리스가 아직 없으면(404) 없다고 답한다")
    func none() async throws {
        ReleaseStubProtocol.reply = .http(404, Data(#"{"message": "Not Found"}"#.utf8))
        #expect(try await client.latest() == nil)
    }

    @Test("요청을 거절하거나, 읽을 수 없거나, 연결이 없으면 실패를 알린다")
    func failures() async {
        ReleaseStubProtocol.reply = .http(403, Data(#"{"message": "API rate limit exceeded"}"#.utf8))
        await #expect(throws: ReleaseClient.Failure.status(403)) { try await client.latest() }

        ReleaseStubProtocol.reply = .http(200, Data("<html>".utf8))
        await #expect(throws: ReleaseClient.Failure.unreadable) { try await client.latest() }

        ReleaseStubProtocol.reply = .offline
        do {
            _ = try await client.latest()
            Issue.record("연결이 없는데 성공했다")
        } catch let failure as ReleaseClient.Failure {
            guard case .network = failure else { Issue.record("network 가 아니다: \(failure)"); return }
        } catch {
            Issue.record("다른 오류: \(error)")
        }
    }
}
