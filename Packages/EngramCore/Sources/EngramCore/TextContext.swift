import Foundation

// MARK: - 텍스트 유틸

public enum TextContext {
    public static func normalize(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 하이라이트가 들어 있는 문장 전체를 찾는다. 빈칸 카드의 "문맥"이 된다.
    public static func sentence(containing target: String, in pageText: String) -> String? {
        let full = normalize(pageText)
        let t = normalize(target)
        guard !t.isEmpty, let r = full.range(of: t) else { return nil }
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", "\u{2022}"]

        var start = r.lowerBound
        var steps = 0
        while start > full.startIndex && steps < 240 {
            let prev = full.index(before: start)
            if terminators.contains(full[prev]) { break }
            start = prev
            steps += 1
        }

        var end = r.upperBound
        steps = 0
        while end < full.endIndex && steps < 240 {
            let c = full[end]
            end = full.index(after: end)
            steps += 1
            if terminators.contains(c) { break }
        }

        let s = String(full[start..<end]).trimmingCharacters(in: .whitespaces)
        // 문맥이 하이라이트 자체와 거의 같으면 빈칸 카드로서 의미가 없다
        if s.count <= t.count + 4 { return nil }
        return s
    }

    /// 선택 범위(페이지 글자 기준)를 둘러싼 문장. 같은 말이 페이지에 여러 번 나와도 정확하다.
    public static func sentence(around range: NSRange, in pageText: String) -> String? {
        let ns = NSString(string: pageText)
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        let stops = CharacterSet(charactersIn: ".!?。！？\u{2022}")

        var start = range.location
        var steps = 0
        while start > 0 && steps < 300 {
            let c = ns.character(at: start - 1)
            if let scalar = Unicode.Scalar(c), stops.contains(scalar) { break }
            start -= 1
            steps += 1
        }
        var end = NSMaxRange(range)
        steps = 0
        while end < ns.length && steps < 300 {
            let c = ns.character(at: end)
            end += 1
            steps += 1
            if let scalar = Unicode.Scalar(c), stops.contains(scalar) { break }
        }
        let sentence = normalize(ns.substring(with: NSRange(location: start, length: end - start)))
        let answer = normalize(ns.substring(with: range))
        guard sentence.contains(answer), sentence.count > answer.count + 4 else { return nil }
        return sentence
    }

    public static func clozeFront(_ card: Card) -> String {
        guard let r = card.prompt.range(of: card.answer) else { return card.prompt }
        let n = min(max(card.answer.count / 2, 3), 14)
        let blank = "［" + String(repeating: "\u{2003}", count: n) + "］"
        return card.prompt.replacingCharacters(in: r, with: blank)
    }
}
