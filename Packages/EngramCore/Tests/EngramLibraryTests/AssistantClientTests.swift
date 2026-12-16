import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// Claude API 대신 정해 둔 답을 돌려준다. 실제 네트워크와 사용자 자료는 쓰지 않는다.
final class AssistantStubProtocol: URLProtocol, @unchecked Sendable {
    enum Reply { case http(Int, Data), offline }
    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var requests: [(URLRequest, Data)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        AssistantStubProtocol.requests.append((request, Self.body(of: request)))
        let reply = AssistantStubProtocol.replies.isEmpty ? .offline : AssistantStubProtocol.replies.removeFirst()
        switch reply {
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

    /// URLProtocol 에는 본문이 스트림으로 온다
    static func body(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            guard n > 0 else { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

/// Messages API 응답 모양 (구조화 출력이 첫 text 블록에 JSON 글자로 온다)
private func message(_ json: String, stop: String = "end_turn", input: Int = 1200, output: Int = 300) -> Data {
    let text = String(data: try! JSONSerialization.data(withJSONObject: [json], options: [.fragmentsAllowed]),
                      encoding: .utf8)!.dropFirst().dropLast()
    return Data("""
    {"id": "msg_test", "type": "message", "role": "assistant", "model": "claude-opus-5-5",
     "content": [{"type": "text", "text": \(text)}],
     "stop_reason": "\(stop)", "usage": {"input_tokens": \(input), "output_tokens": \(output)}}
    """.utf8)
}

@Suite("AI 도우미: Claude 호출과 규칙으로 돌아가기", .serialized)
struct AssistantClientTests {
    let pages = [
        TermSuggester.PageText(page: 0, text: "삼투는 물이 반투과성 막을 지나 농도가 높은 쪽으로 이동하는 현상이다."),
        TermSuggester.PageText(page: 1, text: "확산이란 분자가 농도가 높은 곳에서 낮은 곳으로 퍼져 나가는 현상이다."),
    ]

    var claude: ClaudeAssistant {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [AssistantStubProtocol.self]
        return ClaudeAssistant(key: "test-key", model: .haiku, session: URLSession(configuration: c))
    }

    @Test("키·버전 헤더와 구조화 출력을 보내고, 원문으로 확인되는 후보만 받는다")
    func suggest() async throws {
        AssistantStubProtocol.requests = []
        AssistantStubProtocol.replies = [.http(200, message("""
        {"candidates": [
          {"type": "cloze", "page": 1, "quote": "삼투는 물이 반투과성 막을 지나 농도가 높은 쪽으로 이동하는 현상이다.",
           "term": "반투과성 막", "question": "", "answer": ""},
          {"type": "cloze", "page": 2, "quote": "확산은 열이 퍼지는 현상이다.", "term": "열", "question": "", "answer": ""},
          {"type": "question", "page": 2, "quote": "확산이란 분자가 농도가 높은 곳에서 낮은 곳으로 퍼져 나가는 현상이다.",
           "term": "", "question": "향수 냄새가 방 안에 퍼지는 까닭은?", "answer": "향수 분자가 농도가 낮은 곳으로 확산하기 때문"}
        ]}
        """))]
        let run = try await AssistantRouter.suggest(using: claude, pages: pages, existing: [])
        #expect(run.source == .claude && run.fallback == nil)
        #expect(run.value.count == 2)
        #expect(run.value.map(\.page) == [0, 1])
        #expect(run.usage == AssistantUsage(inputTokens: 1200, outputTokens: 300))

        let (request, body) = try #require(AssistantStubProtocol.requests.first)
        #expect(request.url == ClaudeAssistant.endpoint)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == ClaudeAssistant.apiVersion)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "claude-haiku-5-5")
        #expect(json["thinking"] == nil)
        let config = try #require(json["output_config"] as? [String: Any])
        let format = try #require(config["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect((messages.first?["content"] as? String)?.contains("<page number=\"2\">") == true)
    }

    @Test("연결이 없으면 규칙으로 찾은 후보를 돌려주고 까닭을 단다 (후보마다 쪽 근거가 있다)")
    func offlineFallsBack() async throws {
        AssistantStubProtocol.replies = [.offline]
        let run = try await AssistantRouter.suggest(using: claude, pages: pages, existing: [])
        #expect(run.source == .rules)
        #expect(run.fallback == .offline)
        #expect(!run.value.isEmpty)
        for c in run.value {
            let page = try #require(pages.first { $0.page == c.page })
            #expect(page.text.contains(c.quote))
        }
    }

    @Test("거절하면 답 비교도 규칙으로, 키가 틀리면 돌아가지 않고 알린다")
    func refusalAndKey() async throws {
        AssistantStubProtocol.replies = [.http(200, message("{}", stop: "refusal"))]
        let run = try await AssistantRouter.review(using: claude, question: "삼투란?",
                                                   answer: "물이 반투과성 막을 지나 이동하는 현상",
                                                   attempt: "물이 이동하는 것")
        #expect(run.source == .rules && run.fallback == .refused)
        #expect(!run.value.missing.isEmpty)

        AssistantStubProtocol.replies = [.http(401, Data(#"{"type": "error", "error": {"type": "authentication_error", "message": "invalid x-api-key"}}"#.utf8))]
        await #expect(throws: AssistantError.invalidKey) {
            try await AssistantRouter.review(using: claude, question: "q", answer: "a", attempt: "b")
        }
        #expect(ClaudeAssistant.error(status: 429, body: Data()) == .rateLimited)
        #expect(ClaudeAssistant.error(status: 529, body: Data()) == .overloaded)
        #expect(ClaudeAssistant.error(status: 400, body: Data(#"{"error": {"message": "bad"}}"#.utf8)) == .request("bad"))
    }

    @Test("답 비교: 받은 목록을 정리하고, 끊긴 묶음은 건너뛴 수로 센다")
    func reviewAndTruncation() async throws {
        AssistantStubProtocol.replies = [.http(200, message("""
        {"covered": ["물이 이동"], "missing": ["반투과성 막", " 반투과성 막 "], "wrong": [], "tip": "막을 떠올려요."}
        """))]
        let run = try await AssistantRouter.review(using: claude, question: "삼투란?", answer: "a", attempt: "b")
        #expect(run.source == .claude)
        #expect(run.value == AnswerReview(covered: ["물이 이동"], missing: ["반투과성 막"], tip: "막을 떠올려요."))

        AssistantStubProtocol.replies = [.http(200, message(#"{"candidates": ["#, stop: "max_tokens"))]
        let cut = try await AssistantRouter.suggest(using: claude, pages: pages, existing: [])
        #expect(cut.source == .claude && cut.skipped == 1 && cut.value.isEmpty)
    }

    @Test("키를 화면에 보일 때는 가린다")
    func masked() {
        #expect(APIKeyStore.masked("sk-ant-api03-abcdefghijklmnop") == "sk-ant-…mnop")
        #expect(APIKeyStore.masked("short") == "•••••")
    }
}
