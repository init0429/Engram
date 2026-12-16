import EngramCore
import EngramLibrary
import SwiftUI

/// 정답 종류, 정답, 유형
public struct ProblemEditor: View {
    @Binding var draft: ProblemDraft

    public init(draft: Binding<ProblemDraft>) { self._draft = draft }

    public var body: some View {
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
public struct ProblemSheet: View {
    let docID: UUID
    let pending: PendingProblem
    let onSave: (ProblemDraft, Bool) -> Void

    public init(docID: UUID, pending: PendingProblem, onSave: @escaping (ProblemDraft, Bool) -> Void) {
        self.docID = docID
        self.pending = pending
        self.onSave = onSave
    }
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProblemDraft()

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("문제 카드 만들기").font(.title3.bold())
            if let img = PageImages.image(docID: docID, page: pending.pageIndex, rect: pending.rect) {
                img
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
