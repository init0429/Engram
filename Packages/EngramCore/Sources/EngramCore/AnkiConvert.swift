import Foundation

/// Anki 덱과 Engram 카드 사이를 옮기는 순수 규칙 (v1.0). 파일(SQLite·ZIP)은 EngramLibrary 의 AnkiPackage 가 다룬다.
/// - 글자만 옮긴다. 그림·소리는 빼고, 몇 개를 뺐는지 센다.
/// - 일정: Anki 의 간격(일)을 FSRS 안정도로, 쉬움 계수를 난이도로 옮긴다. 어림이라 정확하지 않다.
public enum AnkiConvert {
    // MARK: HTML → 글자

    /// 태그를 빼고 줄바꿈을 살린다. 그림(<img>)과 소리([sound:…])는 뺀다.
    public static func plainText(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"\[sound:[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)</(div|p|li|tr|h[1-6])>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?is)<(style|script)[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        s = decodeEntities(s)
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ")
        let lines = s.components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        var out: [String] = []
        for line in lines where !(line.isEmpty && (out.last?.isEmpty ?? true)) { out.append(line) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 그림·소리가 들어 있는지
    public static func hasMedia(_ html: String) -> Bool {
        html.range(of: #"(?i)<img\b|\[sound:"#, options: .regularExpression) != nil
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
                                       "middot": "·", "hellip": "…", "ndash": "–", "mdash": "—", "rarr": "→", "larr": "←"]
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<semi])
                var replacement: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    replacement = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if name.hasPrefix("#") {
                    replacement = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    replacement = named[name]
                }
                if let replacement {
                    out += replacement
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }

    /// 글자 → Anki 필드 HTML
    public static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    // MARK: 카드 서식

    /// 카드 서식(qfmt/afmt)에 필드를 채운다. {{FrontSide}}·{{type:…}} 은 비우고, {{#필드}}…{{/필드}} 는 필드가 있을 때만.
    public static func render(_ template: String, fields: [String: String]) -> String {
        var s = template
        // 조건 구역 (겹친 것은 안쪽부터 여러 번)
        for _ in 0..<4 {
            let before = s
            s = replaceSections(s, fields: fields)
            if s == before { break }
        }
        let regex = try! NSRegularExpression(pattern: #"\{\{([^{}]+)\}\}"#)
        let ns = NSString(string: s)
        var out = ""
        var last = 0
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let tag = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let parts = tag.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            let name = parts.last ?? ""
            let filters = parts.dropLast()
            // 앞면은 따로 보이고, 답 쓰기 칸(type:)은 Engram 에 없다. 나머지 필터(cloze:, text:, hint:)는 필드 그대로.
            if name != "FrontSide" && !filters.contains("type") {
                out += fields[name] ?? ""
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    private static func replaceSections(_ s: String, fields: [String: String]) -> String {
        let regex = try! NSRegularExpression(pattern: #"\{\{([#^])([^{}]+)\}\}(.*?)\{\{/\2\}\}"#, options: [.dotMatchesLineSeparators])
        let ns = NSString(string: s)
        var out = ""
        var last = 0
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let kind = ns.substring(with: m.range(at: 1))
            let name = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let body = ns.substring(with: m.range(at: 3))
            let filled = !plainText(fields[name] ?? "").isEmpty || hasMedia(fields[name] ?? "")
            if (kind == "#") == filled { out += body }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    // MARK: 빈칸 (Cloze)

    public struct Cloze: Equatable, Sendable {
        public var number: Int
        public var answer: String
        public var hint: String?
    }

    static var clozeRegex: NSRegularExpression {
        try! NSRegularExpression(pattern: #"\{\{c(\d+)::(.*?)(?:::([^}]*?))?\}\}"#, options: [.dotMatchesLineSeparators])
    }

    /// 글자 안의 빈칸들 (나온 차례대로)
    public static func clozes(in text: String) -> [Cloze] {
        let ns = NSString(string: text)
        return clozeRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            let hint = m.range(at: 3).location == NSNotFound ? nil : ns.substring(with: m.range(at: 3))
            return Cloze(number: Int(ns.substring(with: m.range(at: 1))) ?? 1, answer: ns.substring(with: m.range(at: 2)),
                         hint: hint?.isEmpty == true ? nil : hint)
        }
    }

    /// 빈칸 number 를 가린 글자. 다른 빈칸은 답을 보여 준다. blank 가 nil 이면 모두 보여 준다.
    public static func clozeText(_ text: String, hiding number: Int?, blank: (Cloze) -> String = { c in "[\(c.hint ?? "...")]" }) -> String {
        let ns = NSString(string: text)
        var out = ""
        var last = 0
        for m in clozeRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let n = Int(ns.substring(with: m.range(at: 1))) ?? 1
            let answer = ns.substring(with: m.range(at: 2))
            if n == number {
                let hint = m.range(at: 3).location == NSNotFound ? nil : ns.substring(with: m.range(at: 3))
                out += blank(Cloze(number: n, answer: answer, hint: hint?.isEmpty == true ? nil : hint))
            } else {
                out += answer
            }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// Anki 빈칸 카드 하나를 Engram 카드 모양으로: 빈칸이 한 곳이면 빈칸 카드, 여러 곳이면 질문 카드
    public struct Converted: Equatable, Sendable {
        public var kind: CardKind
        public var prompt: String
        public var answer: String
    }

    public static func convertCloze(_ html: String, number: Int) -> Converted? {
        let text = plainText(html)
        let mine = clozes(in: text).filter { $0.number == number }
        guard !mine.isEmpty else { return nil }
        let answers = mine.map { plainText($0.answer) }.filter { !$0.isEmpty }
        guard !answers.isEmpty else { return nil }
        if mine.count == 1, let only = answers.first {
            let full = clozeText(text, hiding: nil)
            if full.contains(only) { return Converted(kind: .cloze, prompt: full, answer: only) }
        }
        return Converted(kind: .question, prompt: clozeText(text, hiding: number), answer: answers.joined(separator: ", "))
    }

    // MARK: 일정

    /// Anki 카드의 일정 (모음 테이블 값 그대로)
    public struct AnkiSchedule: Equatable, Sendable {
        /// 0 새 카드, 1 익히는 중, 2 복습, 3 다시 익히는 중
        public var type: Int
        /// -1 보류, -2·-3 묻어 둠, 0 새, 1 익히는 중, 2 복습, 3 하루 넘긴 익히는 중
        public var queue: Int
        public var due: Int
        /// 간격(일). 음수면 초
        public var interval: Int
        /// 쉬움 계수 ×1000 (2500 = 2.5)
        public var factor: Int
        public var reps: Int
        public var lapses: Int

        public init(type: Int, queue: Int, due: Int, interval: Int, factor: Int, reps: Int, lapses: Int) {
            self.type = type
            self.queue = queue
            self.due = due
            self.interval = interval
            self.factor = factor
            self.reps = reps
            self.lapses = lapses
        }

        public var suspended: Bool { queue == -1 }
    }

    /// 쉬움 계수 ↔ FSRS 난이도 (2.5 ↔ 5, 1.3 ↔ 9, 3.0 ↔ 3.3)
    public static func difficulty(factor: Int) -> Double {
        guard factor > 0 else { return 5 }
        let ease = Double(factor) / 1000
        return min(10, max(1, 5 + (2.5 - ease) / 0.3))
    }

    public static func factor(difficulty: Double) -> Int {
        let ease = min(3.5, max(1.3, 2.5 - (difficulty - 5) * 0.3))
        return Int((ease * 1000).rounded())
    }

    /// Anki 일정을 Engram 기억 상태로. 복습 중인 카드만 옮기고 나머지는 새 카드로 둔다.
    /// created: 모음을 만든 날(crt, 초) — 복습 카드의 due 는 그날부터 며칠째인지다.
    public static func srs(_ a: AnkiSchedule, created: Date, now: Date) -> SRSState {
        guard (a.type == 2 || a.type == 3), a.interval > 0 else { return SRSState(phase: .new, due: now) }
        var due: Date
        if a.queue == 1 || (a.type == 3 && a.due > 1_000_000_000) {
            due = Date(timeIntervalSince1970: TimeInterval(a.due))   // 익히는 중: 초 단위 시각
        } else {
            due = created.addingTimeInterval(TimeInterval(a.due) * 86_400)
        }
        if due.timeIntervalSince1970 < 0 { due = now }
        let interval = Double(a.interval)
        return SRSState(phase: .review, due: due, stability: max(0.5, interval), difficulty: difficulty(factor: a.factor),
                        reps: max(1, a.reps), lapses: max(0, a.lapses), lastReview: due.addingTimeInterval(-interval * 86_400))
    }

    /// Engram 기억 상태를 Anki 일정으로. position: 새 카드 순서, created: 모음을 만든 날(자정)
    public static func schedule(_ s: SRSState, suspended: Bool, position: Int, created: Date) -> AnkiSchedule {
        let queueOff = suspended ? -1 : nil
        guard s.phase != .new, let last = s.lastReview else {
            return AnkiSchedule(type: 0, queue: queueOff ?? 0, due: position, interval: 0, factor: 0, reps: 0, lapses: 0)
        }
        let interval = max(1, Int((s.due.timeIntervalSince(last) / 86_400).rounded()))
        let day = Int((s.due.timeIntervalSince(created) / 86_400).rounded(.down))
        return AnkiSchedule(type: 2, queue: queueOff ?? 2, due: day, interval: interval,
                            factor: factor(difficulty: s.difficulty), reps: max(1, s.reps), lapses: s.lapses)
    }
}
