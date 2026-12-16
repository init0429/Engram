import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// 네트워크 대신 정해 둔 응답을 돌려준다
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> Data)?
    nonisolated(unsafe) static var requests: [URL] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        StubProtocol.requests.append(request.url!)
        let data = StubProtocol.handler?(request) ?? Data()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                                              headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("나이스 연결", .serialized)
struct NEISClientTests {
    let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: c)
    }()
    let school = School(officeCode: "B10", code: "7000001", name: "가나고등학교", kind: "고등학교")

    func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }

    @Test("키가 없으면 5건씩, 있으면 100건씩 묻고 키를 붙인다")
    func urls() {
        let keyless = NEISClient(key: nil, session: session)
        let q1 = query(keyless.url("SchoolSchedule", ["SD_SCHUL_CODE": "7000001"], page: 1))
        #expect(q1["pSize"] == "5")
        #expect(q1["KEY"] == nil)
        let keyed = NEISClient(key: "  abc  ", session: session)
        let q2 = query(keyed.url("SchoolSchedule", [:], page: 2))
        #expect(q2["pSize"] == "100")
        #expect(q2["pIndex"] == "2")
        #expect(q2["KEY"] == "abc")
        #expect(NEISClient(key: "   ", session: session).key == nil)
    }

    @Test("키 없이 한 해 일정을 다 못 받으면 키가 필요하다고 알린다")
    func needsKey() async {
        StubProtocol.handler = { _ in
            SchoolCalendarFixture.schedule(count: 5, total: 333)
        }
        await #expect(throws: NEISClient.Failure.needsKey) {
            try await NEISClient(key: nil, session: session).events(for: school, from: "20260301", to: "20270228")
        }
    }

    @Test("키가 있으면 쪽을 넘겨 가며 다 받는다")
    func pages() async throws {
        StubProtocol.requests = []
        StubProtocol.handler = { req in
            let page = Int(URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "pIndex" }?.value ?? "1") ?? 1
            return SchoolCalendarFixture.schedule(count: page < 3 ? 100 : 50, total: 250)
        }
        let events = try await NEISClient(key: "k", session: session)
            .events(for: school, from: "20260301", to: "20270228")
        #expect(events.count == 250)
        #expect(StubProtocol.requests.count == 3)
    }
}

enum SchoolCalendarFixture {
    static func schedule(count: Int, total: Int) -> Data {
        let rows = (0..<count).map { i in
            #"{"AA_YMD":"2026\#(String(format: "%02d", 3 + i % 9))\#(String(format: "%02d", 1 + i % 28))","EVENT_NM":"행사","ONE_GRADE_EVENT_YN":"Y","TW_GRADE_EVENT_YN":"Y","THREE_GRADE_EVENT_YN":"Y"}"#
        }.joined(separator: ",")
        return Data(#"{"SchoolSchedule":[{"head":[{"list_total_count":\#(total)},{"RESULT":{"CODE":"INFO-000","MESSAGE":"정상"}}]},{"row":[\#(rows)]}]}"#.utf8)
    }
}
