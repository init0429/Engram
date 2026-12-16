import EngramCore
import EngramLibrary
import SwiftUI

public struct QuestionSheet: View {
    let isEditing: Bool
    let onSave: (String, String, QuestionShape) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var question: String
    @State private var answer: String
    @State private var kind: QuestionShapeKind
    @State private var rubricText: String
    @State private var stepsText: String

    public init(question: String = "", answer: String = "", rubric: [String]? = nil, steps: [String]? = nil,
         isEditing: Bool = false, onDelete: (() -> Void)? = nil,
         onSave: @escaping (String, String, QuestionShape) -> Void) {
        self.isEditing = isEditing
        self.onSave = onSave
        self.onDelete = onDelete
        _question = State(initialValue: question)
        _answer = State(initialValue: answer)
        _kind = State(initialValue: steps != nil ? .sequence : (rubric != nil ? .essay : .plain))
        _rubricText = State(initialValue: (rubric ?? []).joined(separator: "\n"))
        _stepsText = State(initialValue: (steps ?? []).joined(separator: "\n"))
    }

    private var steps: [String] { SequenceCheck.steps(from: stepsText) }

    private var shape: QuestionShape {
        switch kind {
        case .plain: return .plain
        case .essay: return .essay(rubric: nonEmptyLines(rubricText))
        case .sequence: return .sequence(steps: steps)
        }
    }

    /// 순서 카드의 답은 단계를 줄마다 적은 것 (PDF 메모와 예전 앱에서도 읽히게)
    private var savedAnswer: String {
        kind == .sequence ? steps.joined(separator: "\n") : answer
    }

    private let prompts = [
        "왜 이렇게 될까?", "이게 성립하지 않으면 어떻게 될까?", "앞에서 배운 것과 어떻게 연결될까?",
        "이걸 한 문장으로 설명하면?", "반례는 뭐가 있을까?",
    ]

    private var hasAnswer: Bool { !savedAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var canSave: Bool {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch kind {
        case .plain: return true
        case .essay: return hasAnswer && !nonEmptyLines(rubricText).isEmpty
        case .sequence: return steps.count >= 2
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isEditing ? "카드 고치기" : "질문 남기기").font(.title3.bold())
                Spacer()
                Picker("모양", selection: $kind) {
                    ForEach(QuestionShapeKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Text(kind == .plain ? "궁금한 걸 질문으로 적고 내 생각으로 답해 보세요." : kind.help)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("질문", text: $question,
                      prompt: Text(kind == .sequence ? "예: 가스 용접 작업 순서는?" : "예: 왜 이 조건이 꼭 필요할까?"))
                .textFieldStyle(.roundedBorder)

            if !isEditing && kind == .plain {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(prompts, id: \.self) { p in
                            Button(p) { question = p }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }

            if kind != .sequence {
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind == .essay ? "모범 답안" : "내 답 (비워 두면 메모로만 남아요)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $answer)
                        .font(.body)
                        .frame(height: 96)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }
            if kind == .essay {
                VStack(alignment: .leading, spacing: 4) {
                    Text("채점 기준: 답에 꼭 들어가야 할 요소를 한 줄에 하나씩 (다른 표현은 / 로)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $rubricText)
                        .font(.body)
                        .frame(height: 80)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }
            if kind == .sequence {
                VStack(alignment: .leading, spacing: 4) {
                    Text("단계를 맞는 순서대로 한 줄에 하나씩 (앞의 번호는 빼도 돼요) · \(steps.count)단계")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $stepsText)
                        .font(.body)
                        .frame(height: 120)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }

            HStack {
                if let onDelete {
                    Button("삭제", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "저장" : (hasAnswer ? "카드 만들기" : "메모 저장")) {
                    onSave(question, savedAnswer, shape)
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
            }
            if isEditing {
                Text("질문은 페이지에서 끌어서 옮길 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(22)
        .frame(width: 500)
    }
}

// MARK: - 집중 세션 종료

