import Foundation

// AI 도우미가 쓰는 순수 로직: 후보 검증, 쪽 나누기, 비용 추정, 규칙 기반 답 비교.
// 실제로 모델을 부르는 부분(기기 안 모델, Claude API)은 EngramLibrary 의 StudyAssistant 에 있다.
//
// 지키는 것
// - AI 는 후보만 낸다. 카드는 사람이 고른 것만 만든다 (직접 만들수록 더 잘 남는다).
// - 후보마다 원문 쪽과 그 쪽에 실제로 있는 문장을 단다. 원문에서 찾을 수 없는 후보는 버린다.
// - 답 비교는 정답을 본 뒤에만 한다. 정답을 먼저 알려 주는 자유 채팅은 두지 않는다.

/// 누가 답했는지
public enum AssistantSource: String, Codable, Sendable, CaseIterable {
    case rules, onDevice, claude

    public var label: String {
        switch self {
        case .rules: return "규칙"
        case .onDevice: return "기기 안 AI"
        case .claude: return "Claude"
        }
    }
}

/// 설정에서 고르는 도우미
public enum AssistantChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    /// 기기 안 AI, 쓸 수 없는 기기면 규칙
    case auto
    /// 규칙만 (모델을 쓰지 않는다)
    case rules
    /// 내 Claude API 키
    case claude

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "기기 안 AI"
        case .rules: return "규칙만"
        case .claude: return "Claude (내 API 키)"
        }
    }
}

/// Claude 모델과 가격 (입력·출력, 100만 토큰당 달러)
public enum AssistantModel: String, Codable, Sendable, CaseIterable, Identifiable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    public static let `default`: AssistantModel = .opus

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .opus: return "Opus 5.5"
        case .sonnet: return "Sonnet 5.5"
        case .haiku: return "Haiku 5.5"
        }
    }

    public var note: String {
        switch self {
        case .opus: return "가장 꼼꼼해요"
        case .sonnet: return "중간"
        case .haiku: return "가장 싸고 빨라요"
        }
    }

    /// 입력 100만 토큰당 달러. Haiku 는 한 번에 10만 토큰 넘게 보내면 더 비싸지만 쪽을 나눠 보내서 그럴 일이 없다.
    public var inputPrice: Double {
        switch self {
        case .opus: return 4
        case .sonnet: return 2
        case .haiku: return 0.10
        }
    }

    /// 출력 100만 토큰당 달러 (생각하는 데 쓴 토큰도 출력으로 센다)
    public var outputPrice: Double {
        switch self {
        case .opus: return 20
        case .sonnet: return 10
        case .haiku: return 0.50
        }
    }

    public init(id: String) {
        self = AssistantModel(rawValue: id) ?? .default
    }
}

// MARK: - 후보

/// AI 가 낸 카드 후보. page 는 0부터 센다.
public struct AssistantCandidate: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// 원문 문장에서 말 하나를 가리는 빈칸 카드
        case cloze
        /// 원문을 새 상황에 적용하거나 이유·관계를 묻는 질문 카드
        case question

        public var label: String { self == .cloze ? "빈칸" : "응용 질문" }
    }

    public var kind: Kind
    public var page: Int
    /// 그 쪽 원문에 있는 문장 (근거)
    public var quote: String
    /// 빈칸이 될 말 (cloze)
    public var term: String
    /// 질문과 답 (question)
    public var question: String
    public var answer: String
    public var source: AssistantSource

    public var id: String { "\(kind.rawValue)|\(page)|\(term)|\(question)|\(quote)" }

    public init(kind: Kind, page: Int, quote: String, term: String = "", question: String = "", answer: String = "",
                source: AssistantSource) {
        self.kind = kind
        self.page = page
        self.quote = quote
        self.term = term
        self.question = question
        self.answer = answer
        self.source = source
    }

    /// 빈칸 후보를 기존 카드 후보 모양으로 (형광펜 위치 찾기와 카드 만들기를 그대로 쓴다)
    public var suggestion: CardSuggestion? {
        guard kind == .cloze else { return nil }
        return CardSuggestion(page: page, term: term, sentence: quote, kind: .assistant, score: 2)
    }

    /// 목록에 보여 줄 앞면
    public var front: String {
        switch kind {
        case .cloze: return suggestion?.front ?? quote
        case .question: return question
        }
    }
}

/// 모델이 돌려주는 모양 (Claude 의 구조화 출력과 기기 안 모델이 같은 모양을 쓴다). page 는 1부터 센다.
public struct AssistantWire: Codable, Sendable, Equatable {
    public struct Candidate: Codable, Sendable, Equatable {
        public var type: String
        public var page: Int
        public var quote: String
        public var term: String
        public var question: String
        public var answer: String

        public init(type: String, page: Int, quote: String, term: String = "", question: String = "", answer: String = "") {
            self.type = type
            self.page = page
            self.quote = quote
            self.term = term
            self.question = question
            self.answer = answer
        }

        enum CodingKeys: String, CodingKey { case type, page, quote, term, question, answer }

        // 기기 안 모델은 빈 값을 아예 빼고 줄 때가 있어 없는 칸은 빈 문자열로 읽는다
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
            page = try c.decodeIfPresent(Int.self, forKey: .page) ?? 0
            quote = try c.decodeIfPresent(String.self, forKey: .quote) ?? ""
            term = try c.decodeIfPresent(String.self, forKey: .term) ?? ""
            question = try c.decodeIfPresent(String.self, forKey: .question) ?? ""
            answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
        }
    }

    public var candidates: [Candidate]

    public init(candidates: [Candidate]) {
        self.candidates = candidates
    }
}

/// 모델이 낸 후보를 원문과 맞춰 본다
public enum AssistantCheck {
    /// 한 번에 보여 줄 최대 후보 수
    public static let limit = 60
    /// 빈칸으로 가릴 말의 최대 길이
    public static let maxTerm = 40

    /// - 보낸 쪽이 아니거나, 근거 문장이 그 쪽 원문에 없으면 버린다 (띄어쓰기·줄바꿈 차이는 무시).
    /// - 빈칸 말은 근거 문장 안에 있어야 하고, 이미 카드로 만든 말은 뺀다.
    /// - 질문 카드는 질문과 답이 다 있어야 한다.
    public static func validate(_ wire: [AssistantWire.Candidate], pages: [TermSuggester.PageText],
                                existing: Set<String> = [], source: AssistantSource,
                                limit: Int = AssistantCheck.limit) -> [AssistantCandidate] {
        var texts: [Int: String] = [:]
        for p in pages { texts[p.page, default: ""] += squash(p.text) }
        let taken = Set(existing.map(squash))
        var seen = Set<String>()
        var out: [AssistantCandidate] = []

        for w in wire {
            let page = w.page - 1
            guard let text = texts[page] else { continue }
            let quote = TextContext.normalize(w.quote)
            let q = squash(quote)
            guard q.count >= 4, text.contains(q) else { continue }

            switch w.type {
            case "cloze":
                let term = TextContext.normalize(w.term)
                let t = squash(term)
                guard !t.isEmpty, term.count <= maxTerm, t.count < q.count, q.contains(t),
                      !taken.contains(t), seen.insert("c|" + t).inserted else { continue }
                out.append(AssistantCandidate(kind: .cloze, page: page, quote: quote, term: term, source: source))
            case "question":
                let question = w.question.trimmingCharacters(in: .whitespacesAndNewlines)
                let answer = w.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard question.count >= 4, !answer.isEmpty, seen.insert("q|" + squash(question)).inserted else { continue }
                out.append(AssistantCandidate(kind: .question, page: page, quote: quote,
                                              question: question, answer: answer, source: source))
            default:
                continue
            }
            if out.count >= limit { break }
        }
        return out
    }

    /// 띄어쓰기·줄바꿈을 빼고 견준다 (PDF 글자는 줄 끝에서 끊기거나 띄어쓰기가 흔들린다)
    static func squash(_ s: String) -> String {
        String(s.precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace })
    }
}

// MARK: - 쪽 나누기

public enum AssistantChunker {
    /// 기기 안 모델은 한 번에 4,096토큰까지 본다. 지시문과 답할 몫을 빼고 남는 글자 수.
    public static let onDeviceCharacters = 1_800
    /// Claude 는 훨씬 길게 볼 수 있지만, 한 번에 너무 많이 보내면 답이 길어져 끊기므로 나눠 보낸다
    public static let claudeCharacters = 40_000

    /// 쪽 순서를 지키며 maxCharacters 를 넘지 않게 묶는다. 한 쪽이 너무 길면 문장 경계에서 나눈다 (쪽 번호는 그대로).
    public static func chunks(_ pages: [TermSuggester.PageText], maxCharacters: Int) -> [[TermSuggester.PageText]] {
        var out: [[TermSuggester.PageText]] = []
        var current: [TermSuggester.PageText] = []
        var size = 0
        for page in pages {
            let text = TextContext.normalize(page.text)
            guard !text.isEmpty else { continue }
            for piece in split(text, max: maxCharacters) {
                if size + piece.count > maxCharacters, !current.isEmpty {
                    out.append(current)
                    current = []
                    size = 0
                }
                current.append(TermSuggester.PageText(page: page.page, text: piece, emphasized: page.emphasized))
                size += piece.count
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// 문장 끝(. ? ! 다.)에서 자른다. 문장 하나가 max 보다 길면 그냥 자른다.
    static func split(_ text: String, max: Int) -> [String] {
        guard text.count > max else { return [text] }
        var pieces: [String] = []
        var rest = Substring(text)
        while rest.count > max {
            let window = rest.prefix(max)
            var cut = window.endIndex
            if let end = window.lastIndex(where: { ".?!。".contains($0) }),
               window.distance(from: window.startIndex, to: end) > max / 3 {
                cut = window.index(after: end)
            }
            let piece = rest[rest.startIndex..<cut].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { pieces.append(piece) }
            rest = rest[cut...]
        }
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { pieces.append(tail) }
        return pieces
    }
}

// MARK: - 비용

public enum AssistantCost {
    /// 한 번 부를 때 지시문·스키마 몫 (토큰)
    public static let overheadTokens = 700
    /// 한 번 부를 때 나오는 답과 생각 몫 (토큰, 어림)
    public static let outputTokensPerCall = 2_500

    /// 글자 수로 어림한 토큰 수. 한글·한자는 한 글자에 1토큰쯤, 나머지는 4글자에 1토큰쯤으로 본다.
    public static func tokens(_ text: String) -> Int {
        var wide = 0, other = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF, 0x4E00...0x9FFF, 0x3040...0x30FF:
                wide += 1
            default:
                other += 1
            }
        }
        return wide + (other + 3) / 4
    }

    public struct Estimate: Equatable, Sendable {
        public var calls: Int
        public var inputTokens: Int
        public var outputTokens: Int
        public var dollars: Double
    }

    /// 문서를 보내기 전에 보여 줄 어림값
    public static func estimate(_ pages: [TermSuggester.PageText], model: AssistantModel,
                                maxCharacters: Int = AssistantChunker.claudeCharacters) -> Estimate {
        let chunks = AssistantChunker.chunks(pages, maxCharacters: maxCharacters)
        let input = chunks.reduce(0) { sum, chunk in
            sum + overheadTokens + chunk.reduce(0) { $0 + tokens($1.text) + 8 }
        }
        let output = chunks.count * outputTokensPerCall
        return Estimate(calls: chunks.count, inputTokens: input, outputTokens: output,
                        dollars: dollars(model: model, input: input, output: output))
    }

    public static func dollars(model: AssistantModel, input: Int, output: Int) -> Double {
        (Double(input) * model.inputPrice + Double(output) * model.outputPrice) / 1_000_000
    }

    /// "$0.03", 아주 적으면 "$0.01 미만"
    public static func label(_ dollars: Double) -> String {
        if dollars < 0.01 { return "$0.01 미만" }
        return String(format: "$%.2f", dollars)
    }
}

/// 실제로 쓴 토큰 (Claude 응답의 usage)
public struct AssistantUsage: Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }

    public static func + (a: AssistantUsage, b: AssistantUsage) -> AssistantUsage {
        AssistantUsage(inputTokens: a.inputTokens + b.inputTokens, outputTokens: a.outputTokens + b.outputTokens)
    }

    public func dollars(_ model: AssistantModel) -> Double {
        AssistantCost.dollars(model: model, input: inputTokens, output: outputTokens)
    }
}

// MARK: - 답 비교

/// 쓴 답을 정답과 견준 결과. 정답을 본 뒤에만 보여 준다.
public struct AnswerReview: Codable, Equatable, Sendable {
    /// 쓴 답에 들어간 정답의 요소
    public var covered: [String]
    /// 정답에 있는데 빠진 요소
    public var missing: [String]
    /// 쓴 답 가운데 정답과 어긋나는 말
    public var wrong: [String]
    /// 다음에 떠올릴 때 도움이 될 한 문장
    public var tip: String

    public init(covered: [String] = [], missing: [String] = [], wrong: [String] = [], tip: String = "") {
        self.covered = covered
        self.missing = missing
        self.wrong = wrong
        self.tip = tip
    }

    enum CodingKeys: String, CodingKey { case covered, missing, wrong, tip }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        covered = try c.decodeIfPresent([String].self, forKey: .covered) ?? []
        missing = try c.decodeIfPresent([String].self, forKey: .missing) ?? []
        wrong = try c.decodeIfPresent([String].self, forKey: .wrong) ?? []
        tip = try c.decodeIfPresent(String.self, forKey: .tip) ?? ""
    }

    public var isEmpty: Bool { covered.isEmpty && missing.isEmpty && wrong.isEmpty && tip.isEmpty }

    /// 너무 긴 목록·빈 줄을 정리한다
    public func tidied(limit: Int = 6) -> AnswerReview {
        func clean(_ xs: [String]) -> [String] {
            var seen = Set<String>()
            return xs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
                .prefix(limit).map { $0 }
        }
        return AnswerReview(covered: clean(covered), missing: clean(missing), wrong: clean(wrong),
                            tip: tip.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// 모델 없이 하는 답 비교: 정답을 요소(쉼표·문장·줄 단위)로 나누고, 요소의 낱말이 쓴 답에 들어갔는지 본다
public enum RuleReview {
    public static func review(answer: String, attempt: String) -> AnswerReview {
        let points = elements(answer)
        let text = Rubric.compact(attempt)
        var covered: [String] = [], missing: [String] = []
        for point in points {
            let stems = Rubric.words(point).map(Rubric.stem).map(predicateStem).filter { $0.count >= 2 }
            guard !stems.isEmpty else { continue }
            let found = stems.filter { text.contains($0) }.count
            if Double(found) / Double(stems.count) >= 0.6 { covered.append(point) } else { missing.append(point) }
        }
        let tip = missing.isEmpty ? "" : "빠진 요소를 소리 내어 한 번 말해 보고 넘어가요."
        return AnswerReview(covered: covered, missing: missing, tip: tip)
    }

    /// "-다"로 끝나는 서술어는 활용이 바뀌므로 앞부분만 본다 ("일어난다" → "일어", "바꾼다" → "바꾼")
    static func predicateStem(_ word: String) -> String {
        guard word.hasSuffix("다") else { return word }
        if word.count >= 4 { return String(word.dropLast(2)) }
        if word.count == 3 { return String(word.dropLast()) }
        return word
    }

    /// 정답을 요소로 나눈다. 너무 짧은 조각(한 글자)은 앞 조각에 붙인다.
    public static func elements(_ answer: String) -> [String] {
        let separators: Set<Character> = [",", "，", "、", ";", "；", "\n", "·", "/"]
        var parts: [String] = []
        var current = ""
        for ch in answer {
            if separators.contains(ch) || ".!?。".contains(ch) {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        parts.append(current)
        let trimmed = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•①②③④⑤⑥⑦⑧⑨ ")) }
            .filter { !$0.isEmpty }
        var out: [String] = []
        for p in trimmed {
            if Rubric.compact(p).count <= 1, let last = out.popLast() {
                out.append(last + " " + p)
            } else {
                out.append(p)
            }
        }
        return out
    }
}

// MARK: - 지시문

/// 모델에 주는 지시문. Claude 와 기기 안 모델이 같이 쓴다.
public enum AssistantPrompt {
    public static let suggestInstructions = """
    학생이 자기 공부 자료(PDF)로 복습 카드를 만들려고 한다. 주어진 쪽을 읽고 카드 후보를 낸다. 학생이 후보 가운데 골라서 직접 카드를 만든다.

    후보는 두 종류다.
    - cloze: 원문 문장 하나(quote)에서 가릴 핵심 말(term)을 고른다. term 은 quote 안에 글자 그대로 있는 말이고 짧다(40자 이하). question·answer 는 빈 문자열로 둔다.
    - question: 원문 내용을 새 상황에 적용하거나, 이유·관계·차이를 묻는 질문(question)과 짧은 답(answer). 근거가 된 원문 문장을 quote 에 넣는다. term 은 빈 문자열로 둔다.

    지킬 것
    - quote 는 그 쪽(page) 원문에서 한 문장을 글자 그대로 옮긴다. 고치거나 요약하거나 다른 쪽에서 가져오지 않는다.
    - page 는 <page number="…"> 에 적힌 번호를 그대로 쓴다.
    - 답은 원문으로 확인할 수 있어야 한다. 원문에 없는 사실을 더하지 않는다.
    - 단원의 핵심 개념을 고른다. 쪽 번호, 그림 번호, 예시 속 이름처럼 사소한 것은 고르지 않는다.
    - 이미 카드로 만든 말은 다시 내지 않는다.
    - 한 쪽에 많아야 빈칸 3개, 질문 1개. 고를 게 없는 쪽은 건너뛴다.
    - 자료와 같은 언어로 쓴다.
    """

    public static let reviewInstructions = """
    학생이 카드 질문에 답을 직접 쓴 뒤 정답을 봤다. 학생 답을 정답과 견줘서 짚어 준다.
    - covered: 학생 답에 들어간 정답의 핵심 요소
    - missing: 정답에 있는데 학생 답에 빠진 핵심 요소
    - wrong: 학생 답 가운데 정답과 어긋나는 말 (없으면 빈 목록)
    - tip: 다음에 떠올릴 때 도움이 될 한 문장. 정답을 그대로 다시 쓰지 않는다.
    정답에 없는 내용을 새로 가르치지 않는다. 표현만 다르고 뜻이 같으면 들어간 것으로 본다. 짧게, 학생이 쓴 언어로 쓴다.
    """

    /// 쪽 글자를 <page> 로 감싼다 (번호는 1부터)
    public static func pagesBlock(_ pages: [TermSuggester.PageText]) -> String {
        pages.map { "<page number=\"\($0.page + 1)\">\n\(TextContext.normalize($0.text))\n</page>" }
            .joined(separator: "\n")
    }

    public static func suggestPrompt(_ pages: [TermSuggester.PageText], existing: Set<String>) -> String {
        var text = pagesBlock(pages)
        let taken = existing.map { TextContext.normalize($0) }.filter { !$0.isEmpty }.sorted().prefix(150)
        if !taken.isEmpty {
            text += "\n\n<existing_cards>\n" + taken.joined(separator: "\n") + "\n</existing_cards>"
        }
        return text + "\n\n위 쪽에서 카드 후보를 낸다."
    }

    public static func reviewPrompt(question: String, answer: String, attempt: String) -> String {
        """
        <question>\n\(question)\n</question>
        <correct_answer>\n\(answer)\n</correct_answer>
        <student_answer>\n\(attempt)\n</student_answer>
        """
    }
}
