import SwiftUI

// MARK: - 질문 카드의 모양 (질문 · 서술형 · 순서)

/// 질문 도구로 만드는 카드의 모양. 종류는 모두 질문 카드이고, 서술형·순서는 선택 필드를 더한다.
enum QuestionShape: Equatable {
    case plain
    /// 채점 기준 (답에 꼭 들어가야 할 요소)
    case essay(rubric: [String])
    /// 맞는 순서의 단계
    case sequence(steps: [String])

    func apply(to card: inout Card) {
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

    var actionName: String {
        switch self {
        case .plain: return "질문"
        case .essay: return "서술형 카드"
        case .sequence: return "순서 카드"
        }
    }
}

enum QuestionShapeKind: String, CaseIterable, Identifiable {
    case plain = "질문"
    case essay = "서술형"
    case sequence = "순서"

    var id: String { rawValue }

    var help: String {
        switch self {
        case .plain: return "질문과 내 답. 떠올려 보고 답과 비교해요."
        case .essay: return "답에 꼭 들어가야 할 요소를 적어 두면, 써 본 답에 무엇이 빠졌는지 짚어 줘요."
        case .sequence: return "절차나 과정의 단계를 순서대로 적으면, 섞어서 내고 순서를 맞추게 해요."
        }
    }
}

/// 줄마다 하나씩 적은 글 → 목록 (빈 줄은 뺀다)
func nonEmptyLines(_ text: String) -> [String] {
    text.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

// MARK: - 문제 카드 정답 적기

/// 문제 카드를 만들거나 고칠 때 화면에 들고 있는 값
struct ProblemDraft: Equatable {
    var kind: ProblemSpec.AnswerKind = .choice
    var options = 5
    var choices: Set<Int> = []
    /// 단답: 인정하는 답을 / 로 나눠 적는다
    var accepted = ""
    /// 스스로 채점: 정답·해설 (카드의 answer)
    var explanation = ""
    var topic = ""

    init() {}

    init(card: Card) {
        guard let spec = card.problem else { return }
        kind = spec.answerKind
        options = spec.options
        choices = Set(spec.choices ?? [])
        accepted = (spec.accepted ?? []).joined(separator: " / ")
        explanation = spec.answerKind == .selfCheck ? card.answer : ""
        topic = spec.topic ?? ""
    }

    var trimmedTopic: String { topic.trimmingCharacters(in: .whitespacesAndNewlines) }

    var acceptedList: [String] {
        accepted.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var isValid: Bool {
        switch kind {
        case .choice: return !choices.isEmpty
        case .short: return !acceptedList.isEmpty
        case .selfCheck: return true
        }
    }

    /// 풀이 영역은 예전 값을 그대로 둔다
    func spec(keeping old: ProblemSpec?) -> ProblemSpec {
        ProblemSpec(answerKind: kind,
                    choices: kind == .choice ? choices.filter { $0 <= options }.sorted() : nil,
                    optionCount: kind == .choice ? options : nil,
                    accepted: kind == .short ? acceptedList : nil,
                    solutionPage: old?.solutionPage, solutionRect: old?.solutionRect,
                    topic: trimmedTopic.isEmpty ? nil : trimmedTopic)
    }

    /// 카드의 answer: 스스로 채점이면 해설, 아니면 정답을 글로
    func answerText(_ spec: ProblemSpec) -> String {
        if kind == .selfCheck {
            let e = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            return e.isEmpty ? spec.answerText : e
        }
        return spec.answerText
    }
}

/// 정답 종류, 정답, 유형
struct ProblemEditor: View {
    @Binding var draft: ProblemDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("정답", selection: $draft.kind) {
                ForEach(ProblemSpec.AnswerKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch draft.kind {
            case .choice:
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("정답 번호 (여러 개면 모두)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Stepper("보기 \(draft.options)개", value: $draft.options, in: 2...10)
                            .font(.caption)
                            .fixedSize()
                    }
                    ChoicePad(options: draft.options, multiple: true, chosen: $draft.choices, shortcuts: false)
                }
            case .short:
                VStack(alignment: .leading, spacing: 4) {
                    Text("정답 (인정하는 답이 여럿이면 / 로 나눠요. 띄어쓰기·대소문자는 상관없어요)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", text: $draft.accepted, prompt: Text("예: 12 / 십이"))
                        .textFieldStyle(.roundedBorder)
                }
            case .selfCheck:
                VStack(alignment: .leading, spacing: 4) {
                    Text("정답·해설 (선택). 풀이가 PDF에 있으면 만든 다음 풀이 영역을 잡을 수 있어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $draft.explanation)
                        .frame(height: 70)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("유형 (선택). 같은 유형은 연달아 내지 않고 섞어서 내요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("", text: $draft.topic, prompt: Text("예: 이차함수 최대·최소, 용접 결함"))
                    .textFieldStyle(.roundedBorder)
            }
        }
    }
}

/// 리더에서 문제 영역을 잡은 다음 정답을 적는 창
struct ProblemSheet: View {
    let docID: UUID
    let pending: PendingProblem
    let onSave: (ProblemDraft, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProblemDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("문제 카드 만들기").font(.title3.bold())
            if let img = PageImageCache.shared.region(docID: docID, page: pending.pageIndex, rect: pending.rect) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            ProblemEditor(draft: $draft)
            Text("틀린 문제는 잊을 때쯤 다시 풀게 하고, 두 번 이상 틀리면 카드 보관함의 '틀린 문제'에 모아요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            HStack {
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("만들고 풀이 영역 잡기") {
                    onSave(draft, true)
                    dismiss()
                }
                .disabled(!draft.isValid)
                .help("만든 다음 풀이나 해설 부분을 드래그하면 채점할 때 같이 보여요")
                Button("만들기") {
                    onSave(draft, false)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!draft.isValid)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}
