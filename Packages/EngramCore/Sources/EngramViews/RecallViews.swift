import EngramCore
import EngramLibrary
import SwiftUI

/// 가리기 모드에서 가림막을 열었을 때: 떠올렸는지 고르면 복습 한 번으로 친다
public struct RecallPromptBar: View {
    let onForgot: () -> Void
    let onRemembered: () -> Void
    let onSkip: () -> Void

    public init(onForgot: @escaping () -> Void, onRemembered: @escaping () -> Void, onSkip: @escaping () -> Void) {
        self.onForgot = onForgot
        self.onRemembered = onRemembered
        self.onSkip = onSkip
    }

    public var body: some View {
        HStack(spacing: 10) {
            Text("떠올렸나요?").font(.callout.weight(.semibold))
            Button(action: onForgot) {
                Text("몰랐어요").frame(minWidth: 64)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            Button(action: onRemembered) {
                Text("기억났어요").frame(minWidth: 64)
            }
            .buttonStyle(.bordered)
            .tint(.green)
            Button("넘어가기", action: onSkip)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.paperBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15)))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .help("고르면 복습 일정과 공부 기록에 들어가요. 실수했으면 ⌘Z")
    }
}

// MARK: - 덮고 쓴 뒤 비교

public struct RecallCheckSheet: View {
    let check: RecallCheck
    /// (떠올린 카드, 놓친 것 바로 풀기)
    let onFinish: (Set<UUID>, Bool) -> Void

    public init(check: RecallCheck, onFinish: @escaping (Set<UUID>, Bool) -> Void) {
        self.check = check
        self.onFinish = onFinish
    }
    @Environment(\.dismiss) private var dismiss
    @State private var remembered: Set<UUID> = []

    public var body: some View {
        let missed = check.cards.count - remembered.count
        VStack(alignment: .leading, spacing: 14) {
            Text("떠올린 것 확인하기").font(.title3.bold())
            Text("p.\(check.page + 1)에서 칠한 것들이에요. 방금 쓴 글에 들어 있던 것만 체크하세요.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !check.summary.isEmpty {
                Text(check.summary)
                    .font(.callout)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(check.cards) { card in
                        Toggle(isOn: binding(card.id)) {
                            Text(card.summary).lineLimit(3)
                        }
                        .checkboxStyle()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
            HStack {
                Text(missed == 0 ? "다 떠올렸어요!" : "놓친 것 \(missed)개")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(missed == 0 ? Color.green : Color.orange)
                Spacer()
                Button("닫기") {
                    onFinish(remembered, false)
                    dismiss()
                }
                .keyboardShortcut(missed == 0 ? KeyboardShortcut.defaultAction : KeyboardShortcut.cancelAction)
                if missed > 0 {
                    Button("놓친 \(missed)개 바로 풀기") {
                        onFinish(remembered, true)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            Text("다 쓴 다음 확인하면 무엇을 놓쳤는지 알 수 있어요. 일정은 바뀌지 않고 공부 기록에만 남아요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(22)
        .frame(width: 460)
    }

    private func binding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { remembered.contains(id) },
            set: { on in
                if on { remembered.insert(id) } else { remembered.remove(id) }
            }
        )
    }
}
