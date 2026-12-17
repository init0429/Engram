import EngramCore
import EngramLibrary
import SwiftUI

// MARK: - 문제 카드

/// 문제 영역 그림 (가리지 않고 그대로)
public struct ProblemFace: View {
    let card: Card

    public init(card: Card) { self.card = card }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("문제", systemImage: CardVariant.problem.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                if let topic = card.problem?.topic, !topic.isEmpty {
                    Text(topic)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.teal.opacity(0.12)))
                }
            }
            if let rect = card.rect,
               let img = PageImages.image(docID: card.docID, page: card.page, rect: rect) {
                img
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(maxHeight: 520)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                    .accessibilityLabel("p.\(card.page + 1) 문제")
            } else {
                ContentUnavailableView("원본 PDF를 찾을 수 없어요", systemImage: "doc.questionmark",
                                       description: Text("파일을 옮겼다면 라이브러리에서 다시 연결해 주세요."))
            }
        }
    }
}

/// 객관식 번호 고르기 (1~보기 수, 숫자 키로도 고른다)
public struct ChoicePad: View {
    let options: Int
    /// 정답이 여러 개인 문제면 여러 개를 고를 수 있다
    let multiple: Bool
    @Binding var chosen: Set<Int>
    /// 채점한 뒤에는 정답·오답을 색으로
    var answer: Set<Int>? = nil
    /// 숫자 키로 고르기 (입력칸이 있는 창에서는 끈다)
    var shortcuts = true

    public init(options: Int, multiple: Bool, chosen: Binding<Set<Int>>, answer: Set<Int>? = nil, shortcuts: Bool = true) {
        self.options = options
        self.multiple = multiple
        self._chosen = chosen
        self.answer = answer
        self.shortcuts = shortcuts
    }

    public var body: some View {
        HStack(spacing: 10) {
            ForEach(1...options, id: \.self) { n in
                Button {
                    toggle(n)
                } label: {
                    // 글자 크기 설정을 따른다 (보기 칸도 함께 커진다)
                    Text(ProblemSpec.circled(n))
                        .font(.title2.weight(.semibold))
                        .frame(minWidth: 52, minHeight: 46)
                }
                .buttonStyle(.bordered)
                .tint(tint(n))
                .disabled(answer != nil)
                .keyboardShortcut(shortcut(n))
                .accessibilityLabel("\(n)번\(chosen.contains(n) ? ", 고름" : "")")
            }
        }
    }

    private func shortcut(_ n: Int) -> KeyboardShortcut? {
        guard shortcuts, answer == nil, n <= 9 else { return nil }
        return KeyboardShortcut(KeyEquivalent(Character(String(n))), modifiers: [])
    }

    private func toggle(_ n: Int) {
        if chosen.contains(n) {
            chosen.remove(n)
        } else if multiple {
            chosen.insert(n)
        } else {
            chosen = [n]
        }
    }

    private func tint(_ n: Int) -> Color? {
        if let answer {
            if answer.contains(n) { return .green }
            if chosen.contains(n) { return .red }
            return nil
        }
        return chosen.contains(n) ? .accentColor : nil
    }
}

/// 채점 결과, 정답, 풀이 영역
public struct ProblemResultView: View {
    let card: Card
    let spec: ProblemSpec
    /// nil 이면 스스로 채점하는 문제
    let correct: Bool?
    let typed: String
    @Binding var chosen: Set<Int>

    public init(card: Card, spec: ProblemSpec, correct: Bool?, typed: String, chosen: Binding<Set<Int>>) {
        self.card = card
        self.spec = spec
        self.correct = correct
        self.typed = typed
        self._chosen = chosen
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let correct {
                Label(correct ? "맞았어요" : "틀렸어요",
                      systemImage: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.title3.bold())
                    .foregroundStyle(correct ? .green : .red)
            }
            switch spec.answerKind {
            case .choice:
                ChoicePad(options: spec.options, multiple: (spec.choices ?? []).count > 1, chosen: $chosen,
                          answer: Set(spec.choices ?? []))
            case .short:
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("정답").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(spec.answerText).font(.title3.bold()).textSelection(.enabled)
                    if !typed.isEmpty, correct == false {
                        Text("내 답: \(typed)").foregroundStyle(.red)
                    }
                }
            case .selfCheck:
                if !card.answer.isEmpty {
                    NoteBox(title: "정답·해설", text: card.answer)
                }
            }
            if let page = spec.solutionPage, let rect = spec.solutionRect,
               let img = PageImages.image(docID: card.docID, page: page, rect: rect) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("풀이 · p.\(page + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    img
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxHeight: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 틀린 이유 고르기 (오답노트)
public struct MistakePicker: View {
    @Binding var reason: MistakeReason?

    public init(reason: Binding<MistakeReason?>) { self._reason = reason }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("왜 틀렸나요?").font(.callout.weight(.semibold))
            HStack(spacing: 8) {
                ForEach(MistakeReason.allCases) { r in
                    Button {
                        reason = reason == r ? nil : r
                    } label: {
                        Text(r.label).frame(minWidth: 56)
                    }
                    .buttonStyle(.bordered)
                    .tint(reason == r ? .orange : nil)
                    .help(r.hint)
                }
            }
            Text("이유를 남겨 두면 공부 통계와 틀린 문제 모음에서 어디가 약한지 보여요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.07)))
    }
}

// MARK: - 서술형

/// 쓴 답에 채점 기준 요소가 들어갔는지 표시. 점수는 내가 매긴다.
public struct RubricCheck: View {
    let typed: String
    let elements: [String]

    public init(typed: String, elements: [String]) {
        self.typed = typed
        self.elements = elements
    }

    public var body: some View {
        let hits = Rubric.matches(answer: typed, elements: elements)
        let matched = hits.filter { $0 }.count
        let suggestion = Rubric.suggestedRating(matched: matched, total: elements.count)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("채점 기준 \(elements.count)개 중 \(matched)개가 들어갔어요", systemImage: "checklist")
                    .font(.callout.weight(.semibold))
                Spacer()
                Text("권하는 평가: \(suggestion.label)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(suggestion.color.opacity(0.15)))
                    .foregroundStyle(suggestion.color)
            }
            ForEach(Array(zip(elements, hits).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: item.1 ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.1 ? Color.green : Color.secondary)
                    Text(item.0)
                        .foregroundStyle(item.1 ? Color.primary : Color.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.0): \(item.1 ? "들어감" : "빠짐")")
            }
            if typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("답을 쓰지 않아서 들어간 요소가 없어요. 다음에는 생각나는 만큼이라도 써 보세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("낱말이 달라도 뜻이 같으면 들어간 것으로 치고 평가하세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }
}

/// 지난번 복습에서 남긴 설명 — 뒷면에 같이 보인다
public struct NoteBox: View {
    let title: String
    let text: String

    public init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: "text.bubble")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.yellow.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.yellow.opacity(0.35)))
    }
}
