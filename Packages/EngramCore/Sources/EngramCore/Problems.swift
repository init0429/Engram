#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - 문제 카드

/// 기출 PDF 에서 잡은 문제의 정답 (v0.11). 문제 영역은 카드의 page·rect 다.
public struct ProblemSpec: Codable, Equatable, Sendable {
    public enum AnswerKind: String, Codable, Sendable, CaseIterable {
        /// 객관식: 번호를 고르면 바로 채점
        case choice
        /// 단답: 써 넣으면 띄어쓰기·대소문자를 빼고 비교
        case short
        /// 풀이를 보고 스스로 채점 (서술·계산 문제)
        case selfCheck

        public var label: String {
            switch self {
            case .choice: return "객관식"
            case .short: return "단답"
            case .selfCheck: return "풀이 보고 채점"
            }
        }
    }

    public var answerKind: AnswerKind
    /// 객관식 정답 번호 (1부터). 여러 개면 모두 골라야 맞다.
    public var choices: [Int]?
    /// 보기 수 (없으면 5)
    public var optionCount: Int?
    /// 단답으로 인정하는 답들
    public var accepted: [String]?
    /// 풀이·해설 영역 (다른 페이지일 수 있다)
    public var solutionPage: Int?
    public var solutionRect: CGRect?
    /// 유형 (섞어 낼 때 같은 유형이 연달아 나오지 않게 쓴다). 예: "이차함수 최대최소"
    public var topic: String?

    public init(answerKind: AnswerKind, choices: [Int]? = nil, optionCount: Int? = nil, accepted: [String]? = nil,
                solutionPage: Int? = nil, solutionRect: CGRect? = nil, topic: String? = nil) {
        self.answerKind = answerKind
        self.choices = choices
        self.optionCount = optionCount
        self.accepted = accepted
        self.solutionPage = solutionPage
        self.solutionRect = solutionRect
        self.topic = topic
    }

    public var options: Int { min(max(optionCount ?? 5, 2), 10) }

    /// 풀이 영역이 있는지
    public var hasSolution: Bool { solutionPage != nil && solutionRect != nil }

    /// 정답을 글로 (카드 목록·예전 앱용)
    public var answerText: String {
        switch answerKind {
        case .choice:
            let marks = (choices ?? []).sorted().map(ProblemSpec.circled)
            return marks.isEmpty ? "정답 없음" : marks.joined(separator: ", ")
        case .short:
            return (accepted ?? []).joined(separator: " / ")
        case .selfCheck:
            return hasSolution ? "풀이 영역" : "스스로 채점"
        }
    }

    /// 1 → ①
    public static func circled(_ n: Int) -> String {
        guard (1...20).contains(n), let scalar = Unicode.Scalar(0x2460 + n - 1) else { return "\(n)" }
        return String(Character(scalar))
    }

    /// 자동 채점. 스스로 채점하는 문제면 nil.
    public func grade(chosen: Set<Int>, typed: String) -> Bool? {
        switch answerKind {
        case .choice:
            guard let choices, !choices.isEmpty else { return nil }
            return chosen == Set(choices)
        case .short:
            let answer = ShortAnswer.normalize(typed)
            guard !answer.isEmpty else { return false }
            return (accepted ?? []).contains { ShortAnswer.normalize($0) == answer }
        case .selfCheck:
            return nil
        }
    }
}

/// 틀린 이유 (오답노트)
public enum MistakeReason: Int, Codable, Sendable, CaseIterable, Identifiable {
    /// 개념을 몰랐거나 잘못 알았다
    case concept = 1
    /// 계산 실수
    case calculation
    /// 문제를 잘못 읽었다
    case reading
    /// 시간이 모자랐다
    case time

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .concept: return "개념"
        case .calculation: return "계산"
        case .reading: return "독해"
        case .time: return "시간"
        }
    }

    public var hint: String {
        switch self {
        case .concept: return "개념을 몰랐거나 잘못 알았어요"
        case .calculation: return "풀이는 맞는데 계산에서 틀렸어요"
        case .reading: return "문제나 조건을 잘못 읽었어요"
        case .time: return "시간이 모자라 끝까지 못 풀었어요"
        }
    }
}

/// 단답 비교: 띄어쓰기·대소문자·문장부호와 동그라미 숫자(①)의 차이는 같다고 본다
public enum ShortAnswer {
    public static func normalize(_ s: String) -> String {
        var out = ""
        for ch in s.precomposedStringWithCanonicalMapping.lowercased() {
            if let v = ch.unicodeScalars.first?.value, (0x2460...0x2473).contains(v) {
                out += String(v - 0x2460 + 1)
                continue
            }
            if ch.isWhitespace || ch.isPunctuation { continue }
            if let full = ch.unicodeScalars.first?.value, (0xFF10...0xFF19).contains(full) {
                out += String(full - 0xFF10)
                continue
            }
            out.append(ch)
        }
        return out
    }
}

// MARK: - 서술형 채점 기준

/// 쓴 답에 채점 기준의 요소가 들어갔는지 본다. 점수는 사람이 매긴다.
/// - 띄어쓰기와 문장부호 차이는 무시한다 ("빛 에너지" = "빛에너지").
/// - 낱말 끝의 조사 차이는 무시한다 ("엽록체에서" = "엽록체는").
/// - 한 요소에 "/" 로 다른 표현을 적으면 그중 하나만 있어도 된다 ("광합성/탄소 동화").
public enum Rubric {
    /// 요소마다 들어갔는지
    public static func matches(answer: String, elements: [String]) -> [Bool] {
        let text = compact(answer)
        return elements.map { element in
            element.split(separator: "/").contains { alternative in
                let stems = words(String(alternative)).map(stem).filter { !$0.isEmpty }
                return !stems.isEmpty && stems.allSatisfy { text.contains($0) }
            }
        }
    }

    /// 들어간 요소 수로 권하는 평가: 다 → 알맞음, 절반 넘게 → 어려움, 아니면 다시
    public static func suggestedRating(matched: Int, total: Int) -> Rating {
        guard total > 0 else { return .good }
        if matched >= total { return .good }
        if Double(matched) / Double(total) > 0.5 { return .hard }
        return .again
    }

    /// 낱말 끝에 붙는 조사·어미 (긴 것부터 떼어 본다)
    static let particles: [String] = [
        "에서는", "으로는", "에게서", "까지는", "부터는",
        "에서", "으로", "에게", "까지", "부터", "처럼", "보다", "이나", "이며", "이고", "에는", "와는", "과는",
        "은", "는", "이", "가", "을", "를", "에", "의", "로", "와", "과", "도", "만", "나",
    ]

    /// 조사를 뗀 낱말. 다 떼면 너무 짧아지면(한 글자 이하) 그대로 둔다.
    static func stem(_ word: String) -> String {
        let w = compact(word)
        for p in particles where w.hasSuffix(p) && w.count - p.count >= 2 {
            return String(w.dropLast(p.count))
        }
        return w
    }

    static func words(_ s: String) -> [String] {
        s.split { $0.isWhitespace }.map(String.init)
    }

    /// 띄어쓰기·문장부호를 빼고 소문자로
    static func compact(_ s: String) -> String {
        String(s.precomposedStringWithCanonicalMapping.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation })
    }
}

// MARK: - 순서 맞추기

public enum SequenceCheck {
    /// 제자리에 있는 단계 수
    public static func inPlace(_ answer: [String], solution: [String]) -> Int {
        zip(answer, solution).filter { $0 == $1 }.count
    }

    /// 다 맞으면 알맞음, 아니면 다시
    public static func suggestedRating(_ answer: [String], solution: [String]) -> Rating {
        answer == solution ? .good : .again
    }

    /// 단계를 줄마다 적은 글 → 단계 (빈 줄과 앞의 번호 "1." "2)" "①" 는 뺀다)
    public static func steps(from text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { line in
            var l = line.trimmingCharacters(in: .whitespaces)
            if let first = l.unicodeScalars.first?.value, (0x2460...0x2473).contains(first) {
                l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if let dot = l.firstIndex(where: { $0 == "." || $0 == ")" }),
                      l.distance(from: l.startIndex, to: dot) <= 3,
                      l[..<dot].allSatisfy(\.isNumber), !l[..<dot].isEmpty {
                l = String(l[l.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
            }
            return l.isEmpty ? nil : l
        }
    }
}

// MARK: - 오답 모음과 섞어 내기

public enum ProblemReview {
    /// 문제 카드마다 틀린 횟수 (일정과 상관없이 푼 것도 센다. 먼저 떠올리기는 뺀다)
    public static func missCounts(cards: [Card], log: [ReviewEvent]) -> [UUID: Int] {
        let problems = Set(cards.filter { $0.problem != nil }.map(\.id))
        var out: [UUID: Int] = [:]
        for e in log where problems.contains(e.cardID) && e.rating == Rating.again.rawValue
            && e.effectiveKind != .pretest {
            out[e.cardID, default: 0] += 1
        }
        return out
    }

    /// 두 번 이상 틀린 문제 (많이 틀린 것부터, 같으면 최근에 만든 것부터)
    public static func repeatedMisses(cards: [Card], log: [ReviewEvent], minimum: Int = 2) -> [Card] {
        let counts = missCounts(cards: cards, log: log)
        return cards
            .filter { ($0.problem != nil) && (counts[$0.id] ?? 0) >= minimum && !$0.isSuspended }
            .sorted { a, b in
                let ca = counts[a.id] ?? 0, cb = counts[b.id] ?? 0
                return ca != cb ? ca > cb : a.createdAt > b.createdAt
            }
    }

    /// 틀린 이유별 횟수
    public static func reasonCounts(_ log: [ReviewEvent], cardIDs: Set<UUID>? = nil) -> [MistakeReason: Int] {
        var out: [MistakeReason: Int] = [:]
        for e in log {
            guard let m = e.mistake else { continue }
            if let cardIDs, !cardIDs.contains(e.cardID) { continue }
            out[m, default: 0] += 1
        }
        return out
    }

    /// 섞어 낼 때 같은 유형인지 가리는 값: 정해 둔 유형, 없으면 문서
    public static func topicKey(_ card: Card) -> String {
        if let t = card.problem?.topic?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return "t:" + Rubric.compact(t)
        }
        return "d:" + card.docID.uuidString
    }
}

/// 같은 묶음이 연달아 나오지 않게 늘어놓는다 (섞어서 풀기, interleaving).
/// 남은 것이 가장 많은 묶음부터 고르되 바로 앞과 같은 묶음은 피한다. 피할 수 없을 때만 붙인다.
public enum Interleave {
    public static func order<T, G: RandomNumberGenerator>(_ items: [T], key: (T) -> String,
                                                          using rng: inout G) -> [T] {
        var groups: [String: [T]] = [:]
        var keys: [String] = []
        for item in items.shuffled(using: &rng) {
            let k = key(item)
            if groups[k] == nil { keys.append(k) }
            groups[k, default: []].append(item)
        }
        var out: [T] = []
        out.reserveCapacity(items.count)
        var last: String?
        while out.count < items.count {
            // 바로 앞과 다른 묶음 중 가장 많이 남은 것 (같으면 처음 나온 순서. 처음 순서는 섞여 있다)
            var best: String?
            for k in keys where k != last && !(groups[k]?.isEmpty ?? true) {
                if best == nil || groups[k]!.count > groups[best!]!.count { best = k }
            }
            let pick = best ?? last!
            out.append(groups[pick]!.removeFirst())
            last = pick
        }
        return out
    }

    public static func order<T>(_ items: [T], key: (T) -> String) -> [T] {
        var rng = SystemRandomNumberGenerator()
        return order(items, key: key, using: &rng)
    }

    /// 순서는 그대로 두고, 문제 카드가 있는 자리끼리만 유형이 연달아 나오지 않게 바꿔 놓는다
    public static func problemsSpread<G: RandomNumberGenerator>(_ cards: [Card], using rng: inout G) -> [Card] {
        let slots = cards.indices.filter { cards[$0].problem != nil }
        guard slots.count > 2 else { return cards }
        let reordered = order(slots.map { cards[$0] }, key: ProblemReview.topicKey, using: &rng)
        var out = cards
        for (slot, card) in zip(slots, reordered) { out[slot] = card }
        return out
    }

    /// 이어서 같은 묶음이 나온 횟수 (테스트·확인용)
    public static func adjacentRepeats<T>(_ items: [T], key: (T) -> String) -> Int {
        zip(items, items.dropFirst()).filter { key($0) == key($1) }.count
    }
}
