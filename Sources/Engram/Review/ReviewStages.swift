import AVFoundation
import NaturalLanguage
import SwiftUI

// 과목별 복습 단계에서 쓰는 부품들

// MARK: - 단계 표시

/// 이 카드를 어떤 순서로 푸는지 보여 준다 (지금 단계 강조)
struct StageTrail: View {
    let steps: [String]
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                if i > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                Text(step)
                    .font(.caption.weight(i == current ? .semibold : .regular))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(i == current ? Color.accentColor.opacity(0.16) : Color.clear))
                    .foregroundStyle(i == current ? Color.accentColor : (i < current ? Color.secondary : Color.secondary.opacity(0.7)))
            }
        }
    }
}

// MARK: - 줄 맞추기 (Parsons 문제)

/// 섞인 코드 줄을 순서대로 맞춘다. 직접 쓰는 것만큼 배우면서 시간은 덜 든다 (Ericson 외, 2017).
struct ParsonsBoard: View {
    @Binding var lines: [String]
    let solution: [String]
    /// 정답을 본 뒤에는 옮길 수 없고 줄마다 맞았는지 보인다
    let locked: Bool
    /// 코드면 고정폭, 절차 단계면 보통 글꼴
    var monospaced = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(locked ? resultText : (monospaced ? "줄을 올리고 내려서 순서를 맞춰 보세요" : "단계를 올리고 내려서 순서를 맞춰 보세요"),
                      systemImage: locked ? resultSymbol : "arrow.up.arrow.down")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(locked ? resultTint : Color.secondary)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                    HStack(spacing: 6) {
                        Text(line)
                            .font(monospaced ? .system(size: 14, design: .monospaced) : .system(size: 16))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        if !locked {
                            Button { move(i, by: -1) } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(i == 0)
                            Button { move(i, by: 1) } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(i == lines.count - 1)
                        } else {
                            Image(systemName: isRight(i) ? "checkmark" : "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isRight(i) ? Color.green : Color.red)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(rowFill(i)))
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
    }

    private func move(_ i: Int, by d: Int) {
        let j = i + d
        guard lines.indices.contains(i), lines.indices.contains(j) else { return }
        lines.swapAt(i, j)
    }

    private func isRight(_ i: Int) -> Bool {
        solution.indices.contains(i) && lines[i] == solution[i]
    }

    private var rightCount: Int { lines.indices.filter(isRight).count }

    private var resultText: String {
        rightCount == solution.count ? "순서가 다 맞았어요" : "\(solution.count)줄 중 \(rightCount)줄이 제자리예요"
    }

    private var resultSymbol: String { rightCount == solution.count ? "checkmark.circle.fill" : "circle.lefthalf.filled" }

    private var resultTint: Color { rightCount == solution.count ? .green : .orange }

    private func rowFill(_ i: Int) -> Color {
        guard locked else { return Color(nsColor: .textBackgroundColor) }
        return isRight(i) ? Color.green.opacity(0.10) : Color.red.opacity(0.10)
    }

    /// 정답과 다른 순서로 섞는다
    static func shuffled(_ lines: [String]) -> [String] {
        guard lines.count > 1 else { return lines }
        var out = lines.shuffled()
        var tries = 0
        while out == lines && tries < 8 {
            out.shuffle()
            tries += 1
        }
        return out
    }
}

// MARK: - 코드 비교

/// 직접 쓴 코드와 정답 코드를 나란히
struct CodeComparison: View {
    let typed: String
    let answer: String

    private var same: Bool {
        CodeComparison.squash(typed) == CodeComparison.squash(answer)
    }

    /// 공백 차이는 무시하고 비교
    static func squash(_ s: String) -> String {
        var scalars = String.UnicodeScalarView()
        for u in s.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(u) {
            scalars.append(u)
        }
        return String(scalars)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label("비워 뒀어요. 떠오르지 않았다면 '다시'를 고르세요", systemImage: "minus.circle")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else {
                Label(same ? "정답과 똑같아요" : "정답과 나란히 비교해 보세요", systemImage: same ? "checkmark.circle.fill" : "rectangle.split.2x1")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(same ? Color.green : Color.secondary)
                HStack(alignment: .top, spacing: 10) {
                    codeBox("내가 쓴 코드", typed)
                    codeBox("정답", answer)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func codeBox(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - 내 설명

/// 지난번 복습에서 남긴 설명 — 뒷면에 같이 보인다
struct NoteBox: View {
    let title: String
    let text: String

    var body: some View {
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

// MARK: - 발음

/// 외국어 카드의 발음 듣기. 말하는 중에 사라지지 않게 하나를 계속 쥐고 있는다. (화면에서만 부른다)
enum Pronouncer {
    private static let synthesizer = AVSpeechSynthesizer()

    static func speak(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: t)
        if let code = language(of: t) {
            utterance.voice = AVSpeechSynthesisVoice(language: code)
        }
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }

    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    /// 카드에서 한국어가 아닌 쪽 (외국어 낱말이나 문장)
    static func foreignText(_ card: Card) -> String? {
        let candidates = card.kind == .cloze ? [card.answer, card.prompt] : [card.prompt, card.answer]
        return candidates.first { text in
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, let lang = language(of: t) else { return false }
            return lang != "ko"
        }
    }
}
