import EngramCore
import EngramLibrary
import SwiftUI

/// 정답을 본 뒤, 내가 쓴 답에서 빠진 점을 짚어 준다. 누를 때만 부르고, 정답을 먼저 알려 주지 않는다.
/// 카드가 바뀌면 처음 상태로 돌아가도록 부르는 쪽에서 .id(card.id) 를 붙인다.
public struct AnswerFeedbackBox: View {
    let question: String
    let answer: String
    let attempt: String

    public init(question: String, answer: String, attempt: String) {
        self.question = question
        self.answer = answer
        self.attempt = attempt
    }

    @State private var run: AssistantRun<AnswerReview>?
    @State private var loading = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let run {
                result(run)
            } else {
                HStack(spacing: 8) {
                    Button {
                        start()
                    } label: {
                        Label("빠진 점 짚어 보기", systemImage: "sparkles")
                    }
                    .disabled(loading)
                    if loading { ProgressView().controlSize(.small) }
                    Spacer()
                }
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder
    private func result(_ run: AssistantRun<AnswerReview>) -> some View {
        let review = run.value
        VStack(alignment: .leading, spacing: 6) {
            if review.isEmpty {
                Text("짚을 점을 찾지 못했어요.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(review.missing, id: \.self) { line($0, symbol: "circle.dashed", color: .orange, prefix: "빠짐") }
            ForEach(review.wrong, id: \.self) { line($0, symbol: "xmark.circle", color: .red, prefix: "어긋남") }
            ForEach(review.covered, id: \.self) { line($0, symbol: "checkmark.circle", color: .green, prefix: "들어감") }
            if !review.tip.isEmpty {
                Label(review.tip, systemImage: "lightbulb")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(footnote(run))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.06)))
    }

    private func line(_ text: String, symbol: String, color: Color, prefix: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(prefix).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func footnote(_ run: AssistantRun<AnswerReview>) -> String {
        if let reason = run.fallback {
            return "\(reason.errorDescription ?? "AI를 쓸 수 없어요.") 그래서 규칙으로 낱말만 견줬어요."
        }
        switch run.source {
        case .rules: return "규칙으로 낱말만 견줬어요. 뜻이 같아도 표현이 다르면 빠졌다고 나올 수 있어요."
        case .onDevice: return "기기 안 AI가 견줬어요. 틀릴 수 있으니 평가는 직접 하세요."
        case .claude:
            let model = StudySettings.shared.claudeModel
            let cost = run.usage.map { " · 약 " + AssistantCost.label($0.dollars(model)) } ?? ""
            return "Claude \(model.label)가 견줬어요\(cost). 틀릴 수 있으니 평가는 직접 하세요."
        }
    }

    private func start() {
        loading = true
        error = nil
        let assistant = StudySettings.shared.assistant()
        let question = question, answer = answer, attempt = attempt
        task = Task { @MainActor in
            do {
                run = try await AssistantRouter.review(using: assistant, question: question, answer: answer,
                                                       attempt: attempt)
            } catch is CancellationError {
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            loading = false
        }
    }
}
