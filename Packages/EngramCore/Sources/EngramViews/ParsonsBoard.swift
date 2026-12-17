import EngramCore
import SwiftUI

// MARK: - 줄 맞추기 (Parsons 문제)

/// 섞인 코드 줄을 순서대로 맞춘다. 직접 쓰는 것만큼 배우면서 시간은 덜 든다 (Ericson 외, 2017).
public struct ParsonsBoard: View {
    @Binding var lines: [String]
    let solution: [String]
    /// 정답을 본 뒤에는 옮길 수 없고 줄마다 맞았는지 보인다
    let locked: Bool
    /// 코드면 고정폭, 절차 단계면 보통 글꼴
    var monospaced = true

    public init(lines: Binding<[String]>, solution: [String], locked: Bool, monospaced: Bool = true) {
        self._lines = lines
        self.solution = solution
        self.locked = locked
        self.monospaced = monospaced
    }

    /// 글자 크기 설정을 따른다. body 밖에 둬야 예전 Swift(CI) 가 타입 검사를 빨리 끝낸다
    private var lineFont: Font { monospaced ? Font.callout.monospaced() : Font.body }

    public var body: some View {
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
                            .font(lineFont)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        if !locked {
                            Button { move(i, by: -1) } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(i + 1)번째 줄 위로")
                            .disabled(i == 0)
                            Button { move(i, by: 1) } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(i + 1)번째 줄 아래로")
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
        guard locked else { return Color.paperBackground }
        return isRight(i) ? Color.green.opacity(0.10) : Color.red.opacity(0.10)
    }

    /// 정답과 다른 순서로 섞는다
    public static func shuffled(_ lines: [String]) -> [String] {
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
