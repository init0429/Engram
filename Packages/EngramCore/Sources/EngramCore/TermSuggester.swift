import Foundation

/// 문서에서 찾은 빈칸 카드 후보. 카드는 사용자가 고른 것만 만든다 (자동으로 만들지 않는다).
public struct CardSuggestion: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// "X란 …이다", "…을 X라고 한다", "X is defined as …"
        case definition
        /// 굵은 글씨로 강조한 말
        case emphasis
        /// "미토콘드리아(mitochondria)" 처럼 풀이를 붙인 용어
        case gloss
        /// AI 도우미가 원문 문장에서 고른 말
        case assistant

        public var label: String {
            switch self {
            case .definition: return "정의"
            case .emphasis: return "강조"
            case .gloss: return "용어"
            case .assistant: return "AI"
            }
        }
    }

    /// 0부터 센 페이지
    public var page: Int
    /// 빈칸이 될 말
    public var term: String
    /// 용어가 들어 있는 문장 (카드 앞면 문맥)
    public var sentence: String
    public var kind: Kind
    public var score: Double

    public var id: String { "\(page)|\(term)|\(sentence)" }

    public init(page: Int, term: String, sentence: String, kind: Kind, score: Double) {
        self.page = page
        self.term = term
        self.sentence = sentence
        self.kind = kind
        self.score = score
    }

    /// 정의는 '정의' 색, 나머지는 '핵심' 색으로 칠한다
    public var mark: Mark { kind == .definition ? .definition : .key }

    /// 카드 앞면 미리 보기 (빈칸으로 가린 문장)
    public var front: String {
        TextContext.clozeFront(Card(id: UUID(), docID: UUID(), page: page, kind: .cloze, prompt: sentence, answer: term))
    }
}

/// 핵심 용어·정의 찾기. 규칙 기반이라 빠르고 기기 안에서만 돈다.
public enum TermSuggester {
    public struct PageText: Sendable {
        public var page: Int
        public var text: String
        /// 굵은 글씨로 쓰인 짧은 말들 (PDF 글꼴에서 앱이 찾아 넘긴다)
        public var emphasized: [String]

        public init(page: Int, text: String, emphasized: [String] = []) {
            self.page = page
            self.text = text
            self.emphasized = emphasized
        }
    }

    /// 문서 전체에서 후보를 찾는다. 이미 카드로 만든 말(existingAnswers)은 뺀다.
    public static func suggest(pages: [PageText], existingAnswers: Set<String> = [], limit: Int = 40) -> [CardSuggestion] {
        let pairs = wordPairs(pages.map(\.text))
        let pageSentences = pages.map { sentences(fromPDFText: $0.text, pairs: pairs) }
        let fullText = pageSentences.flatMap { $0 }.joined(separator: " ")
        let existing = Set(existingAnswers.map(key))
        var found: [CardSuggestion] = []

        for (page, sentences) in zip(pages, pageSentences) {
            for sentence in sentences {
                for (term, kind) in definitions(in: sentence, fullText: fullText) {
                    found.append(CardSuggestion(page: page.page, term: term, sentence: sentence, kind: kind,
                                                score: kind == .definition ? 3 : 1.5))
                }
            }
            for raw in page.emphasized {
                let term = clean(join(raw, pairs: pairs))
                guard isPlausibleTerm(term),
                      let sentence = sentences.first(where: { $0.contains(term) && $0.count > term.count + 4 })
                else { continue }
                found.append(CardSuggestion(page: page.page, term: term, sentence: sentence, kind: .emphasis, score: 2))
            }
        }

        // 여러 곳에 나오는 말일수록 중요하다
        let lowerFull = fullText.lowercased()
        for i in found.indices {
            let n = occurrences(of: found[i].term.lowercased(), in: lowerFull)
            found[i].score += min(2, Double(max(0, n - 1)) * 0.25)
        }

        // 같은 말은 점수가 높은(같으면 앞 페이지) 하나만
        var best: [String: CardSuggestion] = [:]
        for s in found where !existing.contains(key(s.term)) {
            let k = key(s.term)
            if let cur = best[k] {
                if s.score > cur.score || (s.score == cur.score && s.page < cur.page) { best[k] = s }
            } else {
                best[k] = s
            }
        }
        let top = best.values.sorted { a, b in
            a.score != b.score ? a.score > b.score : (a.page, a.term) < (b.page, b.term)
        }.prefix(limit)
        // 보여 줄 때는 문서 순서대로
        return top.sorted { ($0.page, $0.sentence.count, $0.term) < ($1.page, $1.sentence.count, $1.term) }
    }

    static let maxSentence = 260
    private static let stops: Set<Character> = [".", "!", "?", "。", "！", "？", "\u{2022}"]

    /// PDF 페이지 글자(줄바꿈 포함)에서 낱말 가운데서 끊긴 줄(광합\n성)과 단락의 경계를 가려 문장으로 나눈다.
    /// - 한글 두 글자 사이에서 줄이 바뀌었는데, 문서의 다른 낱말 안에 그 두 글자가 붙어 나오면 붙인다.
    /// - 마침표 없이 끝나는 짧은 줄(제목, 글머리)과 빈 줄은 문장의 끝으로 본다.
    static func sentences(fromPDFText raw: String, pairs: Set<String> = []) -> [String] {
        let lines = raw.components(separatedBy: .newlines).map(TextContext.normalize)
        let lengths = lines.map(\.count).filter { $0 > 0 }.sorted()
        let median = lengths.isEmpty ? 0 : lengths[lengths.count / 2]
        let short = min(25, median / 2)

        var out: [String] = []
        var current = ""
        func flush() {
            let s = current.trimmingCharacters(in: .whitespaces)
            if s.count > 4, s.count <= maxSentence { out.append(s) }
            current = ""
        }
        for line in lines {
            guard !line.isEmpty else { flush(); continue }
            if let last = current.last {
                current += joins(last, line, pairs: pairs) ? "" : " "
            }
            for ch in line {
                current.append(ch)
                if stops.contains(ch) { flush() }
            }
            if line.count <= short, let last = line.last, !stops.contains(last) { flush() }
        }
        flush()
        return out
    }

    /// 줄바꿈이 섞인 짧은 말(굵은 글씨 등)을 한 줄로
    static func join(_ raw: String, pairs: Set<String>) -> String {
        var out = ""
        for line in raw.components(separatedBy: .newlines).map(TextContext.normalize) where !line.isEmpty {
            if let last = out.last {
                out += joins(last, line, pairs: pairs) ? "" : " "
            }
            out += line
        }
        return out
    }

    /// 문서의 낱말 안에서 붙어 나오는 한글 두 글자 (줄바꿈을 건너지 않은 것만)
    static func wordPairs(_ texts: [String]) -> Set<String> {
        var pairs = Set<String>()
        for text in texts {
            for word in text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
                var prev: Character?
                for ch in word {
                    if let p = prev, isHangul(p), isHangul(ch) { pairs.insert(String([p, ch])) }
                    prev = ch
                }
            }
        }
        return pairs
    }

    /// 줄 끝 글자 a 와 다음 줄을 빈칸 없이 붙일지
    private static func joins(_ a: Character, _ next: String, pairs: Set<String>) -> Bool {
        guard let b = next.first else { return false }
        if isHangul(a), isHangul(b), pairs.contains(String([a, b])) { return true }
        // 다음 줄이 조사로 시작하면 앞 낱말에 붙는다 ("미토콘드리아\n는", "DNA\n를").
        // '이' 는 "이 반응" 처럼 앞말과 따로 쓰는 말과 헷갈려서 뺀다.
        guard a.isLetter || a.isNumber || a == ")" else { return false }
        let token = next.prefix { !$0.isWhitespace && !$0.isPunctuation }
        return particles.contains(String(token))
    }

    private static let particles: Set<String> = [
        "은", "는", "가", "을", "를", "의", "에", "와", "과", "도", "로", "으로", "에서", "에게",
        "라고", "이라고", "이다", "이며", "이고", "란", "이란", "라는", "이라는",
    ]

    private static func isHangul(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value, c.unicodeScalars.count == 1 else { return false }
        return (0xAC00...0xD7A3).contains(v)
    }

    /// 문장 나누기 (이미 한 줄로 된 글)
    static func sentences(in text: String) -> [String] {
        sentences(fromPDFText: TextContext.normalize(text))
    }

    /// PDF 페이지 글자(줄바꿈이 섞인 원문)에서 후보 낱말이 있는 자리.
    /// 먼저 후보 문장이 원문 어디인지 (빈칸·줄바꿈은 빼고 맞춰) 찾고, 그 안에서 낱말을 찾는다.
    /// 낱말 가운데서 줄이 바뀌어도 찾는다. anywhere 면 문장을 못 찾았을 때 페이지의 첫 자리.
    public static func locate(term: String, sentence: String, in pageText: String, anywhere: Bool = false) -> NSRange? {
        var pattern = ""
        var prev: Character?
        for ch in TextContext.normalize(term) {
            if ch == " " {
                pattern += "\\s+"
            } else {
                if let p = prev, p != " " { pattern += "(?:\\r?\\n)?" }
                pattern += NSRegularExpression.escapedPattern(for: String(ch))
            }
            prev = ch
        }
        guard !pattern.isEmpty, let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = NSString(string: pageText)

        // 빈칸을 뺀 원문과, 그 글자가 원문의 몇 번째인지
        var squashed: [unichar] = []
        var map: [Int] = []
        squashed.reserveCapacity(ns.length)
        for i in 0..<ns.length where !isSpace(ns.character(at: i)) {
            squashed.append(ns.character(at: i))
            map.append(i)
        }
        let target = Array(sentence.utf16).filter { !isSpace($0) }
        if let start = firstIndex(of: target, in: squashed) {
            let lo = map[start], hi = map[start + target.count - 1] + 1
            if let m = re.firstMatch(in: pageText, range: NSRange(location: lo, length: hi - lo)) { return m.range }
        }
        return anywhere ? re.firstMatch(in: pageText, range: NSRange(location: 0, length: ns.length))?.range : nil
    }

    private static func isSpace(_ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func firstIndex(of needle: [unichar], in hay: [unichar]) -> Int? {
        guard let first = needle.first, needle.count <= hay.count else { return nil }
        var i = 0
        while i <= hay.count - needle.count {
            if hay[i] == first, hay[i..<(i + needle.count)].elementsEqual(needle) { return i }
            i += 1
        }
        return nil
    }

    // MARK: 정의 문장

    /// NSRegularExpression 은 만든 뒤에는 바뀌지 않아 여러 스레드에서 써도 된다.
    /// 예전 SDK에는 Sendable 표시가 없어서 감싸 둔다.
    private struct Pattern: @unchecked Sendable {
        let re: NSRegularExpression
        let korean: Bool
    }

    private static func regex(_ pattern: String, korean: Bool = false) -> Pattern {
        // 패턴은 코드에 고정돼 있어서 실패할 수 없다
        Pattern(re: try! NSRegularExpression(pattern: pattern, options: []), korean: korean)
    }

    private static let koreanVerbs = "(?:말한다|뜻한다|의미한다|가리킨다|일컫는다|말합니다|뜻합니다|의미합니다|가리킵니다|일컫습니다)"

    /// 묶음 1이 용어. korean 이면 조사 '이' 와 조사 붙은 낱말을 따진다.
    private static let patterns: [Pattern] = [
        // 광합성이란 … / 광합성(이)라 함은 …
        regex("^(.{1,25}?)(?:란|라 함은|라고 함은)\\s", korean: true),
        // 세포 호흡은 … 을 말한다
        regex("^(.{1,25}?)(?:은|는)\\s.{2,}(?:을|를)\\s?" + koreanVerbs),
        // 효소는 … 로 정의된다
        regex("^(.{1,25}?)(?:은|는)\\s.{2,}(?:정의된다|정의한다|정의됩니다|정의할 수 있다)"),
        // … 을 광합성이라고 한다 / 부른다
        regex("(?:^|\\s)([^\\s,()\"“”]{1,15}(?:\\s[^\\s,()\"“”]{1,15})?)라고\\s?(?:한다|부른다|합니다|부릅니다|하며|부르며|하고|불린다|불립니다|칭한다)", korean: true),
        // X is defined as / X refers to / X means
        regex("^(?:The |A |An )?([A-Za-z][A-Za-z0-9-]*(?: [A-Za-z][A-Za-z0-9-]*){0,3}) (?:is|are) (?:defined as|the term for)\\b"),
        regex("^(?:The |A |An )?([A-Za-z][A-Za-z0-9-]*(?: [A-Za-z][A-Za-z0-9-]*){0,3}) (?:refers? to|means)\\b"),
        // … is called X / known as X / referred to as X / termed X
        regex("\\b(?:is|are) (?:called|known as|referred to as|termed) (?:an? |the )?[\"“]?([A-Za-z][A-Za-z0-9-]*(?: [A-Za-z][A-Za-z0-9-]*){0,2})"),
    ]

    private static let glossPattern =
        regex("([가-힣]{2,12})\\s?\\((?:[A-Za-z][A-Za-z -]{1,40}|[\\u4E00-\\u9FFF]{1,10})\\)")

    /// 한 문장에서 찾은 (용어, 종류)
    static func definitions(in sentence: String, fullText: String = "") -> [(String, CardSuggestion.Kind)] {
        var out: [(String, CardSuggestion.Kind)] = []
        let ns = NSString(string: sentence)
        let whole = NSRange(location: 0, length: ns.length)
        for p in patterns {
            guard let m = p.re.firstMatch(in: sentence, range: whole), m.range(at: 1).location != NSNotFound else { continue }
            var term = clean(ns.substring(with: m.range(at: 1)))
            if p.korean { term = stripCopula(dropParticleWords(term), fullText: fullText) }
            if isPlausibleTerm(term), sentence.contains(term) { out.append((term, .definition)) }
        }
        for m in glossPattern.re.matches(in: sentence, range: whole) {
            let term = clean(ns.substring(with: m.range(at: 1)))
            if isPlausibleTerm(term), !out.contains(where: { $0.0 == term }) { out.append((term, .gloss)) }
        }
        return out
    }

    /// "광합성이란" 의 '이' 는 대개 조사지만 "고양이란" 처럼 낱말의 일부일 수도 있다.
    /// 받침 뒤의 '이' 는 조사로 보되, 문서에 "고양이는/를/가" 처럼 '이' 까지 한 낱말로 쓰인 흔적만 있으면 남긴다.
    static func stripCopula(_ term: String, fullText: String) -> String {
        guard term.count >= 3, term.hasSuffix("이") else { return term }
        let stem = String(term.dropLast())
        guard let last = stem.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value),
              (last.value - 0xAC00) % 28 != 0 else { return term }   // 받침이 없으면 '이' 는 낱말의 일부
        let wholeWord = ["는", "를", "가", "와", "로"].contains { fullText.contains(term + $0) }
        let stemWord = ["은", "을", "과", "으로"].contains { fullText.contains(stem + $0) }
        return wholeWord && !stemWord ? term : stem
    }

    /// "과정을 광합성이" 처럼 앞 낱말이 조사로 끝나면 그 낱말은 용어가 아니다.
    static func dropParticleWords(_ term: String) -> String {
        var words = term.split(separator: " ").map(String.init)
        let particles = ["을", "를", "은", "는", "에", "에서", "로", "으로", "와", "과", "가", "의", "도", "만", "이며", "이고"]
        while words.count > 1, let first = words.first, particles.contains(where: { first.hasSuffix($0) }) {
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }

    // MARK: 거르기

    private static let leadingNoise = ["이것", "그것", "이는", "이를", "이러한", "그러한", "이와 같은", "다음", "여기서",
                                       "위", "아래", "즉", "또한", "그리고", "하지만", "이", "그", "this", "that",
                                       "these", "those", "it", "they", "which", "what"]

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”'‘’*·-–—:;,")))
        for prefix in ["The ", "the ", "A ", "An "] where t.hasPrefix(prefix) { t = String(t.dropFirst(prefix.count)) }
        // "natural selection by" → "natural selection"
        let trailing: Set<String> = ["by", "in", "of", "for", "and", "or", "to", "with", "from", "which", "that", "is", "are"]
        var words = t.split(separator: " ").map(String.init)
        while words.count > 1, let last = words.last, trailing.contains(last.lowercased()) { words.removeLast() }
        return words.joined(separator: " ")
    }

    static func isPlausibleTerm(_ t: String) -> Bool {
        guard (2...30).contains(t.count) else { return false }
        guard t.rangeOfCharacter(from: .letters) != nil else { return false }
        if t.rangeOfCharacter(from: CharacterSet(charactersIn: ".?!。,()[]{}\"“”")) != nil { return false }
        let lower = t.lowercased()
        if leadingNoise.contains(lower) { return false }
        if leadingNoise.contains(where: { lower.hasPrefix($0 + " ") }) { return false }
        // 낱말이 너무 많으면 용어가 아니라 구절이다
        if t.split(separator: " ").count > 4 { return false }
        return true
    }

    static func key(_ s: String) -> String {
        TextContext.normalize(s).lowercased()
    }

    private static func occurrences(of needle: String, in hay: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var n = 0
        var range = hay.startIndex..<hay.endIndex
        while let r = hay.range(of: needle, range: range) {
            n += 1
            range = r.upperBound..<hay.endIndex
            if n > 50 { break }
        }
        return n
    }
}
