import EngramCore
import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

// AI 도우미. 할 일은 두 가지뿐이다.
//  1) 문서에서 카드·응용 질문 후보 내기 (늘 원문 쪽과 문장을 근거로 단다, 사람이 고른다)
//  2) 쓴 답과 정답을 견줘 빠진 점 짚기 (정답을 본 뒤에만)
// 답을 바로 주는 자유 채팅은 두지 않는다.
//
// 구현은 셋: 규칙(TermSuggester·RuleReview), 기기 안 모델(macOS·iPadOS 26 이상), Claude API(사용자 키).
// 모델을 쓸 수 없거나 연결이 끊기면 규칙으로 돌아간다 (AssistantRouter).

/// 한 번 부른 결과
public struct AssistantRun<Value> {
    public var value: Value
    /// 실제로 답한 쪽
    public var source: AssistantSource
    /// Claude 를 썼으면 쓴 토큰
    public var usage: AssistantUsage?
    /// 나눠 보낸 묶음 가운데 모델이 답하지 않아 건너뛴 수
    public var skipped: Int
    /// 고른 도우미 대신 규칙으로 답했다면 그 까닭
    public var fallback: AssistantError?

    public init(value: Value, source: AssistantSource, usage: AssistantUsage? = nil, skipped: Int = 0,
                fallback: AssistantError? = nil) {
        self.value = value
        self.source = source
        self.usage = usage
        self.skipped = skipped
        self.fallback = fallback
    }
}

public protocol StudyAssistant: Sendable {
    var source: AssistantSource { get }
    /// 문서 쪽들에서 카드 후보를 낸다. progress 는 0…1.
    func suggest(pages: [TermSuggester.PageText], existing: Set<String>,
                 progress: (@Sendable (Double) -> Void)?) async throws -> AssistantRun<[AssistantCandidate]>
    /// 쓴 답을 정답과 견준다 (정답을 본 뒤에만 부른다)
    func review(question: String, answer: String, attempt: String) async throws -> AssistantRun<AnswerReview>
}

public enum AssistantError: Error, Equatable, LocalizedError, Sendable {
    /// 인터넷 연결이 없거나 끊겼다
    case offline
    /// API 키가 없다
    case noKey
    /// API 키가 틀렸거나 쓸 수 없다 (401·403)
    case invalidKey
    /// 너무 자주 불렀거나 한도를 넘었다 (429)
    case rateLimited
    /// 서버가 바쁘거나 문제가 있다 (5xx·529)
    case overloaded
    /// 모델이 답하지 않기로 했다
    case refused
    /// 답이 길어서 끊겼다
    case truncated
    /// 읽을 수 없는 답
    case badResponse
    /// 그 밖의 요청 오류 (400 등)
    case request(String)
    /// 이 기기에서 기기 안 모델을 쓸 수 없다
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .offline: return "인터넷에 연결되어 있지 않아요."
        case .noKey: return "Claude API 키를 설정에서 넣어 주세요."
        case .invalidKey: return "API 키를 쓸 수 없어요. 설정에서 키를 확인해 주세요."
        case .rateLimited: return "요청이 너무 많거나 사용 한도에 닿았어요. 잠시 뒤에 다시 해 주세요."
        case .overloaded: return "Claude 서버가 바빠요. 잠시 뒤에 다시 해 주세요."
        case .refused: return "모델이 이 요청에는 답하지 않았어요."
        case .truncated: return "답이 너무 길어서 끊겼어요."
        case .badResponse: return "모델의 답을 읽지 못했어요."
        case .request(let message): return "요청을 처리하지 못했어요: \(message)"
        case .unavailable(let reason): return reason
        }
    }

    /// 사용자가 손봐야 하는 문제(키)면 규칙으로 돌아가지 않고 알린다
    public var needsUserAction: Bool {
        self == .noKey || self == .invalidKey
    }
}

// MARK: - 규칙

/// 모델 없이 도는 도우미. 늘 쓸 수 있고, 다른 도우미가 안 될 때 돌아오는 곳.
public struct RuleAssistant: StudyAssistant {
    public init() {}

    public var source: AssistantSource { .rules }

    public func suggest(pages: [TermSuggester.PageText], existing: Set<String>,
                        progress: (@Sendable (Double) -> Void)?) async throws -> AssistantRun<[AssistantCandidate]> {
        let found = TermSuggester.suggest(pages: pages, existingAnswers: existing)
        progress?(1)
        let candidates = found.map {
            AssistantCandidate(kind: .cloze, page: $0.page, quote: $0.sentence, term: $0.term, source: .rules)
        }
        return AssistantRun(value: candidates, source: .rules)
    }

    public func review(question: String, answer: String, attempt: String) async throws -> AssistantRun<AnswerReview> {
        AssistantRun(value: RuleReview.review(answer: answer, attempt: attempt), source: .rules)
    }
}

// MARK: - Claude API

/// 사용자 키로 Claude Messages API 를 부른다. 공식 Swift SDK 가 없어 HTTPS 로 직접 부른다.
/// 답은 구조화 출력(output_config.format)으로 받아 정해진 JSON 모양만 읽는다.
public struct ClaudeAssistant: StudyAssistant {
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2026-10-21"

    public var key: String
    public var model: AssistantModel
    public var session: URLSession
    public var endpoint: URL

    public init(key: String, model: AssistantModel = .default, session: URLSession = .shared,
                endpoint: URL = ClaudeAssistant.endpoint) {
        self.key = key
        self.model = model
        self.session = session
        self.endpoint = endpoint
    }

    public var source: AssistantSource { .claude }

    public func suggest(pages: [TermSuggester.PageText], existing: Set<String>,
                        progress: (@Sendable (Double) -> Void)?) async throws -> AssistantRun<[AssistantCandidate]> {
        let chunks = AssistantChunker.chunks(pages, maxCharacters: AssistantChunker.claudeCharacters)
        var wire: [AssistantWire.Candidate] = []
        var usage = AssistantUsage()
        var skipped = 0
        for (i, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            do {
                let (data, used) = try await send(system: AssistantPrompt.suggestInstructions,
                                                  prompt: AssistantPrompt.suggestPrompt(chunk, existing: existing),
                                                  schema: Self.candidateSchema, effort: "medium", maxTokens: 16_000)
                usage = usage + used
                wire += try JSONDecoder().decode(AssistantWire.self, from: data).candidates
            } catch AssistantError.refused {
                skipped += 1
            } catch AssistantError.truncated {
                skipped += 1
            }
            progress?(Double(i + 1) / Double(max(chunks.count, 1)))
        }
        let candidates = AssistantCheck.validate(wire, pages: pages, existing: existing, source: .claude)
        return AssistantRun(value: candidates, source: .claude, usage: usage, skipped: skipped)
    }

    public func review(question: String, answer: String, attempt: String) async throws -> AssistantRun<AnswerReview> {
        let (data, used) = try await send(system: AssistantPrompt.reviewInstructions,
                                          prompt: AssistantPrompt.reviewPrompt(question: question, answer: answer,
                                                                               attempt: attempt),
                                          schema: Self.reviewSchema, effort: "low", maxTokens: 4_000)
        let review = try JSONDecoder().decode(AnswerReview.self, from: data).tidied()
        return AssistantRun(value: review, source: .claude, usage: used)
    }

    /// 요청 하나. 구조화 출력의 JSON 글자(첫 text 블록)와 쓴 토큰을 돌려준다.
    func send(system: String, prompt: String, schema: [String: Any], effort: String,
              maxTokens: Int) async throws -> (Data, AssistantUsage) {
        guard !key.isEmpty else { throw AssistantError.noKey }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: Self.body(
            model: model, system: system, prompt: prompt, schema: schema, effort: effort, maxTokens: maxTokens))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .timedOut, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
                throw AssistantError.offline
            default:
                throw AssistantError.offline
            }
        }
        guard let http = response as? HTTPURLResponse else { throw AssistantError.badResponse }
        guard http.statusCode == 200 else { throw Self.error(status: http.statusCode, body: data) }
        return try Self.parse(data)
    }

    static func body(model: AssistantModel, system: String, prompt: String, schema: [String: Any],
                     effort: String, maxTokens: Int) -> [String: Any] {
        [
            "model": model.rawValue,
            "max_tokens": maxTokens,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
            "output_config": [
                "effort": effort,
                "format": ["type": "json_schema", "schema": schema],
            ] as [String: Any],
        ]
    }

    /// 200 응답에서 구조화 출력 JSON 을 꺼낸다. 거절·끊김은 오류로 알린다.
    static func parse(_ data: Data) throws -> (Data, AssistantUsage) {
        struct Message: Decodable {
            struct Block: Decodable {
                var type: String
                var text: String?
            }
            struct Usage: Decodable {
                var input_tokens: Int?
                var output_tokens: Int?
            }
            var content: [Block]?
            var stop_reason: String?
            var usage: Usage?
        }
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else { throw AssistantError.badResponse }
        // 거절된 답은 정해 둔 모양을 따르지 않을 수 있어 content 를 읽기 전에 본다
        switch message.stop_reason {
        case "refusal": throw AssistantError.refused
        case "max_tokens": throw AssistantError.truncated
        default: break
        }
        let usage = AssistantUsage(inputTokens: message.usage?.input_tokens ?? 0,
                                   outputTokens: message.usage?.output_tokens ?? 0)
        guard let text = message.content?.first(where: { $0.type == "text" })?.text else {
            throw AssistantError.badResponse
        }
        return (Data(text.utf8), usage)
    }

    static func error(status: Int, body: Data) -> AssistantError {
        struct Envelope: Decodable {
            struct Detail: Decodable {
                var type: String?
                var message: String?
            }
            var error: Detail?
        }
        let message = (try? JSONDecoder().decode(Envelope.self, from: body))?.error?.message ?? "HTTP \(status)"
        switch status {
        case 401, 403: return .invalidKey
        case 429: return .rateLimited
        case 500...599: return .overloaded
        default: return .request(message)
        }
    }

    // 구조화 출력 스키마: 모든 칸을 required 로 두고 쓰지 않는 칸은 빈 문자열로 받는다
    static let candidateSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "candidates": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "type": ["type": "string", "enum": ["cloze", "question"]],
                        "page": ["type": "integer"],
                        "quote": ["type": "string"],
                        "term": ["type": "string"],
                        "question": ["type": "string"],
                        "answer": ["type": "string"],
                    ],
                    "required": ["type", "page", "quote", "term", "question", "answer"],
                    "additionalProperties": false,
                ] as [String: Any],
            ] as [String: Any],
        ],
        "required": ["candidates"],
        "additionalProperties": false,
    ]

    static let reviewSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "covered": ["type": "array", "items": ["type": "string"]] as [String: Any],
            "missing": ["type": "array", "items": ["type": "string"]] as [String: Any],
            "wrong": ["type": "array", "items": ["type": "string"]] as [String: Any],
            "tip": ["type": "string"],
        ],
        "required": ["covered", "missing", "wrong", "tip"],
        "additionalProperties": false,
    ]
}

// MARK: - 기기 안 모델

/// 기기 안 모델을 쓸 수 있는지
public enum OnDeviceStatus: Equatable, Sendable {
    case available
    case unavailable(String)

    public var isAvailable: Bool { self == .available }

    public var message: String {
        switch self {
        case .available: return "이 기기에서 쓸 수 있어요. 문서가 기기 밖으로 나가지 않아요."
        case .unavailable(let reason): return reason
        }
    }

    public static var current: OnDeviceStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, macCatalyst 26.0, *) {
            return OnDeviceAssistant.status
        }
        #endif
        return .unavailable("기기 안 AI는 macOS·iPadOS 26 이상에서 쓸 수 있어요.")
    }
}

#if canImport(FoundationModels)
/// Apple 기기 안 모델(Foundation Models). 한 번에 4,096토큰까지 보므로 쪽을 잘게 나눠 보낸다.
@available(macOS 26.0, iOS 26.0, macCatalyst 26.0, *)
public struct OnDeviceAssistant: StudyAssistant {
    public init() {}

    public var source: AssistantSource { .onDevice }

    public static var status: OnDeviceStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable("이 기기는 Apple Intelligence를 지원하지 않아요.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("시스템 설정에서 Apple Intelligence를 켜면 쓸 수 있어요.")
        case .unavailable(.modelNotReady):
            return .unavailable("기기 안 모델을 내려받는 중이에요. 조금 뒤에 다시 해 주세요.")
        case .unavailable:
            return .unavailable("지금은 기기 안 AI를 쓸 수 없어요.")
        }
    }

    public func suggest(pages: [TermSuggester.PageText], existing: Set<String>,
                        progress: (@Sendable (Double) -> Void)?) async throws -> AssistantRun<[AssistantCandidate]> {
        guard Self.status.isAvailable else { throw AssistantError.unavailable(Self.status.message) }
        let schema = try Self.candidateSchema()
        let chunks = AssistantChunker.chunks(pages, maxCharacters: AssistantChunker.onDeviceCharacters)
        var wire: [AssistantWire.Candidate] = []
        var skipped = 0
        for (i, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            // 묶음마다 새 세션: 앞 묶음의 대화가 쌓여 4,096토큰을 넘지 않게
            let session = LanguageModelSession(instructions: AssistantPrompt.suggestInstructions)
            do {
                let response = try await session.respond(to: AssistantPrompt.suggestPrompt(chunk, existing: []),
                                                         schema: schema)
                let decoded = try JSONDecoder().decode(AssistantWire.self, from: Data(response.content.jsonString.utf8))
                wire += decoded.candidates
            } catch let error as LanguageModelSession.GenerationError {
                if case .unsupportedLanguageOrLocale = error {
                    throw AssistantError.unavailable("기기 안 AI가 이 문서의 언어를 지원하지 않아요.")
                }
                skipped += 1
            } catch is DecodingError {
                skipped += 1
            }
            progress?(Double(i + 1) / Double(max(chunks.count, 1)))
        }
        let candidates = AssistantCheck.validate(wire, pages: pages, existing: existing, source: .onDevice)
        return AssistantRun(value: candidates, source: .onDevice, skipped: skipped)
    }

    public func review(question: String, answer: String, attempt: String) async throws -> AssistantRun<AnswerReview> {
        guard Self.status.isAvailable else { throw AssistantError.unavailable(Self.status.message) }
        let session = LanguageModelSession(instructions: AssistantPrompt.reviewInstructions)
        do {
            let response = try await session.respond(
                to: AssistantPrompt.reviewPrompt(question: question, answer: answer, attempt: attempt),
                schema: try Self.reviewSchema())
            let review = try JSONDecoder().decode(AnswerReview.self, from: Data(response.content.jsonString.utf8))
            return AssistantRun(value: review.tidied(), source: .onDevice)
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .unsupportedLanguageOrLocale:
                throw AssistantError.unavailable("기기 안 AI가 이 언어를 지원하지 않아요.")
            case .refusal, .guardrailViolation:
                throw AssistantError.refused
            case .exceededContextWindowSize:
                throw AssistantError.truncated
            default:
                throw AssistantError.badResponse
            }
        } catch is DecodingError {
            throw AssistantError.badResponse
        }
    }

    // @Generable 매크로는 명령줄 도구에 없어서 스키마를 직접 만든다 (Claude 와 같은 모양)
    static func candidateSchema() throws -> GenerationSchema {
        let text = DynamicGenerationSchema(type: String.self)
        let candidate = DynamicGenerationSchema(name: "Candidate", properties: [
            .init(name: "type", description: "cloze 또는 question",
                  schema: DynamicGenerationSchema(name: "CandidateType", anyOf: ["cloze", "question"])),
            .init(name: "page", description: "<page number> 에 적힌 쪽 번호", schema: DynamicGenerationSchema(type: Int.self)),
            .init(name: "quote", description: "그 쪽 원문에서 글자 그대로 옮긴 한 문장", schema: text),
            .init(name: "term", description: "cloze 일 때 quote 안에서 가릴 짧은 말, 아니면 빈 문자열", schema: text),
            .init(name: "question", description: "question 일 때 질문, 아니면 빈 문자열", schema: text),
            .init(name: "answer", description: "question 일 때 짧은 답, 아니면 빈 문자열", schema: text),
        ])
        let root = DynamicGenerationSchema(name: "Candidates", properties: [
            .init(name: "candidates", schema: DynamicGenerationSchema(arrayOf: candidate, maximumElements: 8)),
        ])
        return try GenerationSchema(root: root, dependencies: [])
    }

    static func reviewSchema() throws -> GenerationSchema {
        let list = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), maximumElements: 6)
        let root = DynamicGenerationSchema(name: "AnswerReview", properties: [
            .init(name: "covered", description: "학생 답에 들어간 정답의 핵심 요소", schema: list),
            .init(name: "missing", description: "정답에 있는데 빠진 핵심 요소", schema: list),
            .init(name: "wrong", description: "학생 답 가운데 정답과 어긋나는 말", schema: list),
            .init(name: "tip", description: "다음에 떠올릴 때 도움이 될 한 문장",
                  schema: DynamicGenerationSchema(type: String.self)),
        ])
        return try GenerationSchema(root: root, dependencies: [])
    }
}
#endif

// MARK: - 고르기와 돌아가기

public enum AssistantRouter {
    /// 설정에 맞는 도우미. Claude 는 키와 동의가 있어야 쓴다 (없으면 기기 안 AI → 규칙).
    public static func preferred(choice: AssistantChoice, model: AssistantModel, key: String?,
                                 session: URLSession = .shared) -> any StudyAssistant {
        switch choice {
        case .rules:
            return RuleAssistant()
        case .claude:
            if let key, !key.isEmpty { return ClaudeAssistant(key: key, model: model, session: session) }
            return onDeviceOrRules()
        case .auto:
            return onDeviceOrRules()
        }
    }

    public static func onDeviceOrRules() -> any StudyAssistant {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, macCatalyst 26.0, *), OnDeviceAssistant.status.isAvailable {
            return OnDeviceAssistant()
        }
        #endif
        return RuleAssistant()
    }

    /// 후보 찾기. 모델을 쓸 수 없거나 연결이 끊기면 규칙으로 찾은 후보를 돌려주고 까닭을 단다.
    /// 키 문제처럼 사용자가 손봐야 하는 오류는 그대로 던진다.
    public static func suggest(using assistant: any StudyAssistant, pages: [TermSuggester.PageText],
                               existing: Set<String>,
                               progress: (@Sendable (Double) -> Void)? = nil) async throws
        -> AssistantRun<[AssistantCandidate]> {
        do {
            return try await assistant.suggest(pages: pages, existing: existing, progress: progress)
        } catch let error as AssistantError where !error.needsUserAction && assistant.source != .rules {
            var run = try await RuleAssistant().suggest(pages: pages, existing: existing, progress: progress)
            run.fallback = error
            return run
        }
    }

    /// 답 비교. 같은 방식으로 규칙에 기댄다.
    public static func review(using assistant: any StudyAssistant, question: String, answer: String,
                              attempt: String) async throws -> AssistantRun<AnswerReview> {
        do {
            return try await assistant.review(question: question, answer: answer, attempt: attempt)
        } catch let error as AssistantError where !error.needsUserAction && assistant.source != .rules {
            var run = try await RuleAssistant().review(question: question, answer: answer, attempt: attempt)
            run.fallback = error
            return run
        }
    }
}

// MARK: - 키 보관

/// Claude API 키는 키체인에만 둔다 (설정 파일·동기화·내보내기에 넣지 않는다)
public enum APIKeyStore {
    static let service = "com.theprofessor.engram.claude-api"
    static let account = "default"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    @discardableResult
    public static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        delete()
        var q = query
        q[kSecValueData as String] = Data(trimmed.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    public static func delete() {
        SecItemDelete(query as CFDictionary)
    }

    /// 화면에 보여 줄 때는 앞 일곱 글자(sk-ant-)와 끝 네 글자만
    public static func masked(_ key: String) -> String {
        guard key.count > 8 else { return String(repeating: "•", count: key.count) }
        return String(key.prefix(7)) + "…" + String(key.suffix(4))
    }
}

extension StudySettings {
    /// Claude 를 골랐는데 아직 쓸 준비가 안 됐으면 그 까닭 (화면에 보여 준다)
    public var claudeBlocker: String? {
        guard aiChoice == .claude else { return nil }
        if !claudeAdult { return "Claude를 쓰려면 설정 › AI에서 나이를 확인해 주세요." }
        if APIKeyStore.load() == nil { return "Claude를 쓰려면 설정 › AI에서 API 키를 넣어 주세요." }
        if !claudeConsent { return "Claude를 쓰려면 설정 › AI에서 보내는 내용에 동의해 주세요." }
        return nil
    }
}

extension StudySettings {
    /// 지금 찾기에 쓸 도우미 이름
    public var assistantLabel: String {
        switch aiChoice {
        case .rules: return "규칙"
        case .claude where claudeBlocker == nil: return "Claude"
        default: return OnDeviceStatus.current.isAvailable ? "기기 안 AI" : "규칙"
        }
    }
}
