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
