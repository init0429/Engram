import Foundation

/// 손글씨 답 (v0.12): 펜슬로 연습장에 쓴 답을 글자로 읽어 정답과 견준다.
/// 글자 인식은 틀릴 수 있어서 너그럽게 본다. 결과는 평가 단추를 미리 골라 두는 데만 쓰고, 평가는 사람이 한다.
/// - 띄어쓰기·대소문자·문장부호·동그라미 숫자 차이는 같다고 본다 (단답 채점과 같다).
/// - 정답 뒤에 조사나 말을 덧붙여 써도 정답이 들어 있으면 같다고 본다 ("엽록체에서" ⊃ "엽록체"). 두 글자 이상인 정답만.
/// - 한두 글자만 다르면 '거의 같음'이다. 인식 실수일 수도, 맞춤법 실수일 수도 있어 사람이 정한다.
/// - 정답에 "/" 로 다른 표현을 적었으면 그중 하나와 견준다.
public enum HandwrittenAnswer {
    public enum Verdict: Int, Comparable, Sendable {
        /// 읽은 글자가 없다
        case unreadable
        case different
        /// 한두 글자 다르다
        case close
        case match

        public static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }

        public var label: String {
            switch self {
            case .unreadable: return "글자를 읽지 못했어요"
            case .different: return "정답과 달라요"
            case .close: return "정답과 거의 같아요"
            case .match: return "정답과 같아요"
            }
        }
    }

    public struct Result: Equatable, Sendable {
        public var verdict: Verdict
        /// 정답에 가장 가까운 인식 결과 (못 읽었으면 빈 문자열)
        public var read: String

        public init(verdict: Verdict, read: String) {
            self.verdict = verdict
            self.read = read
        }
    }

    /// candidates: 인식기가 준 후보 (줄마다 몇 개, 줄을 이어 붙인 것도). 가장 좋은 결과를 고른다.
    public static func check(candidates: [String], answer: String) -> Result {
        let alternatives = answer.split(separator: "/").map { ShortAnswer.normalize(String($0)) }.filter { !$0.isEmpty }
        let reads = candidates.map { ($0.trimmingCharacters(in: .whitespacesAndNewlines), ShortAnswer.normalize($0)) }
            .filter { !$0.1.isEmpty }
        guard let first = reads.first else { return Result(verdict: .unreadable, read: "") }
        guard !alternatives.isEmpty else { return Result(verdict: .different, read: first.0) }
        var best = Result(verdict: .different, read: first.0)
        for (raw, read) in reads {
            for target in alternatives {
                let v = verdict(read: read, target: target)
                if v > best.verdict { best = Result(verdict: v, read: raw) }
                if best.verdict == .match { return best }
            }
        }
        return best
    }

    /// 평가 단추를 미리 골라 둔다: 같으면 알맞음, 다르면 다시, 거의 같으면 사람이 고른다
    public static func suggestedRating(_ verdict: Verdict) -> Rating? {
        switch verdict {
        case .match: return .good
        case .different: return .again
        case .close, .unreadable: return nil
        }
    }

    /// 정답 길이에 따라 봐줄 글자 수 (두 글자 이하는 하나도 안 봐준다: "2" 와 "3" 은 다른 답)
    public static func allowance(for length: Int) -> Int {
        switch length {
        case ...2: return 0
        case 3...6: return 1
        default: return 2
        }
    }

    static func verdict(read: String, target: String) -> Verdict {
        if read == target { return .match }
        let n = target.count
        if n >= 2, read.contains(target) { return .match }
        let allow = allowance(for: n)
        guard allow > 0 else { return .different }
        if distance(read, target) <= allow { return .close }
        // 정답 앞뒤로 다른 말을 같이 썼을 때: 정답 길이만큼씩 잘라 본다
        let chars = Array(read)
        if chars.count > n {
            for width in max(1, n - 1)...(n + 1) where width <= chars.count {
                for start in 0...(chars.count - width) {
                    if distance(String(chars[start..<(start + width)]), target) <= allow { return .close }
                }
            }
        }
        return .different
    }

    /// 글자 단위 편집 거리 (넣기·빼기·바꾸기)
    public static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }
}
