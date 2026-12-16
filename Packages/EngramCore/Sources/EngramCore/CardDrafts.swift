import Foundation

// MARK: - 질문 카드의 모양 (질문 · 서술형 · 순서)

/// 질문 도구로 만드는 카드의 모양. 종류는 모두 질문 카드이고, 서술형·순서는 선택 필드를 더한다.
public enum QuestionShape: Equatable, Sendable {
    case plain
    /// 채점 기준 (답에 꼭 들어가야 할 요소)
    case essay(rubric: [String])
    /// 맞는 순서의 단계
    case sequence(steps: [String])

    public func apply(to card: inout Card) {
        switch self {
        case .plain:
            card.rubric = nil
            card.steps = nil
        case .essay(let rubric):
            card.rubric = rubric.isEmpty ? nil : rubric
            card.steps = nil
        case .sequence(let steps):
            card.steps = steps.count >= 2 ? steps : nil
            card.rubric = nil
        }
    }

    public var actionName: String {
        switch self {
        case .plain: return "질문"
        case .essay: return "서술형 카드"
        case .sequence: return "순서 카드"
        }
    }
}

public enum QuestionShapeKind: String, CaseIterable, Identifiable, Sendable {
    case plain = "질문"
    case essay = "서술형"
    case sequence = "순서"

    public var id: String { rawValue }

    public var help: String {
        switch self {
        case .plain: return "질문과 내 답. 떠올려 보고 답과 비교해요."
        case .essay: return "답에 꼭 들어가야 할 요소를 적어 두면, 써 본 답에 무엇이 빠졌는지 짚어 줘요."
        case .sequence: return "절차나 과정의 단계를 순서대로 적으면, 섞어서 내고 순서를 맞추게 해요."
        }
    }
}

/// 줄마다 하나씩 적은 글 → 목록 (빈 줄은 뺀다)
public func nonEmptyLines(_ text: String) -> [String] {
    text.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

// MARK: - 문제 카드 정답 적기

/// 문제 카드를 만들거나 고칠 때 화면에 들고 있는 값
public struct ProblemDraft: Equatable, Sendable {
    public var kind: ProblemSpec.AnswerKind = .choice
    public var options = 5
    public var choices: Set<Int> = []
    /// 단답: 인정하는 답을 / 로 나눠 적는다
    public var accepted = ""
    /// 스스로 채점: 정답·해설 (카드의 answer)
    public var explanation = ""
    public var topic = ""

    public init() {}

    public init(card: Card) {
        guard let spec = card.problem else { return }
        kind = spec.answerKind
        options = spec.options
        choices = Set(spec.choices ?? [])
        accepted = (spec.accepted ?? []).joined(separator: " / ")
        explanation = spec.answerKind == .selfCheck ? card.answer : ""
        topic = spec.topic ?? ""
    }

    public var trimmedTopic: String { topic.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var acceptedList: [String] {
        accepted.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public var isValid: Bool {
        switch kind {
        case .choice: return !choices.isEmpty
        case .short: return !acceptedList.isEmpty
        case .selfCheck: return true
        }
    }

    /// 풀이 영역은 예전 값을 그대로 둔다
    public func spec(keeping old: ProblemSpec?) -> ProblemSpec {
        ProblemSpec(answerKind: kind,
                    choices: kind == .choice ? choices.filter { $0 <= options }.sorted() : nil,
                    optionCount: kind == .choice ? options : nil,
                    accepted: kind == .short ? acceptedList : nil,
                    solutionPage: old?.solutionPage, solutionRect: old?.solutionRect,
                    topic: trimmedTopic.isEmpty ? nil : trimmedTopic)
    }

    /// 카드의 answer: 스스로 채점이면 해설, 아니면 정답을 글로
    public func answerText(_ spec: ProblemSpec) -> String {
        if kind == .selfCheck {
            let e = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            return e.isEmpty ? spec.answerText : e
        }
        return spec.answerText
    }
}

// MARK: - 시간 글자

/// 공부한 시간 (초 → '3분', '1시간 5분')
public func formatDuration(_ seconds: Double) -> String {
    let s = Int(seconds)
    if s < 60 { return "\(s)초" }
    if s < 3600 { return "\(s / 60)분" }
    return "\(s / 3600)시간 \((s % 3600) / 60)분"
}
