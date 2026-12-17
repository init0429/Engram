import AppKit
import SwiftUI

// MARK: - 진행 안내 카드 (화면 왼쪽 아래)

struct TutorialCoach: View {
    @ObservedObject private var tutorial = Tutorial.shared
    @EnvironmentObject var app: AppState
    @State private var collapsed = false

    /// 반투명 재질 대신 불투명 배경 — PDF 위에서도 글자가 또렷하게
    private let surface = Color(nsColor: .textBackgroundColor)
    private let body2 = Color.primary.opacity(0.82)

    var body: some View {
        if tutorial.active {
            VStack(alignment: .leading, spacing: 0) {
                head
                if !collapsed {
                    VStack(alignment: .leading, spacing: 12) {
                        if let step = tutorial.current {
                            stepBody(step)
                        } else {
                            finishedBody
                        }
                    }
                    .padding(16)
                }
            }
            .frame(width: 330, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
            .animation(.easeOut(duration: 0.2), value: tutorial.done)
            .animation(.easeOut(duration: 0.2), value: collapsed)
        }
    }

    // 강조색 띠 — 흰 글씨로 대비 확보
    private var head: some View {
        HStack(spacing: 8) {
            Image(systemName: "graduationcap.fill")
            Text("튜토리얼").font(.subheadline.weight(.bold))
            Text("\(tutorial.done.count) / \(TutorialStep.allCases.count)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .opacity(0.85)
            Spacer()
            progress
            Button {
                collapsed.toggle()
            } label: {
                Image(systemName: collapsed ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(collapsed ? "펼치기" : "접기")
            .accessibilityLabel(collapsed ? "튜토리얼 펼치기" : "튜토리얼 접기")
            Button {
                tutorial.end()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("튜토리얼 닫기")
            .accessibilityLabel("튜토리얼 닫기")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.accentColor)
    }

    private var progress: some View {
        HStack(spacing: 4) {
            ForEach(TutorialStep.allCases) { s in
                let isDone = tutorial.isDone(s)
                let isCurrent = tutorial.current == s
                Capsule()
                    .fill(Color.white.opacity(isDone ? 1 : (isCurrent ? 0.6 : 0.28)))
                    .frame(width: isCurrent ? 14 : 6, height: 6)
                    .help(s.title)
            }
        }
    }

    @ViewBuilder
    private func stepBody(_ step: TutorialStep) -> some View {
        HStack(spacing: 10) {
            Image(systemName: step.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.accentColor.opacity(0.14)))
            Text("\(step.rawValue + 1). \(step.title)")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
        }
        Text(step.detail)
            .font(.system(size: 13.5))
            .foregroundStyle(body2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        if !step.keys.isEmpty {
            HStack(spacing: 6) {
                ForEach(step.keys, id: \.self) { KeyCap(text: $0) }
            }
        }
        HStack {
            if step == .review {
                Button("연습 복습 시작") { app.startPracticeReview() }
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
            Button("이 단계 건너뛰기") { tutorial.complete(step) }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
        }
    }

    @ViewBuilder
    private var finishedBody: some View {
        Text("다 해 봤어요")
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
        Text("이제 공부할 파일을 열어서 똑같이 쓰면 돼요. PDF 말고 사진, Word, PPT, 한글, 마크다운도 열려요. 연습에서 만든 카드는 실제 복습과 기록에 들어가지 않아요.")
            .font(.system(size: 13.5))
            .foregroundStyle(body2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("연습 문서 지우고 시작") {
                tutorial.end()
                app.removePracticeDocuments()
                app.selection = .home
                app.presentOpenPanel()
            }
            .buttonStyle(.borderedProminent)
            Spacer()
            Button("남겨 두기") { tutorial.end() }
                .help("연습 문서는 사이드바에 '연습' 표시로 남아요")
        }
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.25), radius: 0, y: 1.5)
            )
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.3)))
    }
}

// MARK: - 첫 실행 환영 화면

struct WelcomeSheet: View {
    let onStart: () -> Void
    let onSkip: () -> Void
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: intro
                case 1: loop
                default: start
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(page)

            Divider()
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(i == page ? Color.accentColor : Color.primary.opacity(0.15))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if page < 2 {
                    Button("건너뛰기", action: onSkip)
                        .buttonStyle(.borderless)
                    Button("다음") { withAnimation(.easeOut(duration: 0.22)) { page += 1 } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("나중에 할게요", action: onSkip)
                        .keyboardShortcut(.cancelAction)
                    Button("튜토리얼 시작", action: onStart)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
        }
        .frame(width: 600, height: 440)
        .clipped()
    }

    private var intro: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Engram에 오신 걸 환영해요").font(.largeTitle.bold())
            Text("PDF를 읽으면서 칠한 곳을 나중에 가려 놓고 떠올려 볼 수 있어요.\n까먹을 때쯤 다시 꺼내 줘서 오래 기억하게 도와줘요.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .padding(32)
    }

    private var loop: some View {
        VStack(spacing: 26) {
            Text("이렇게 써요").font(.title.bold())
            HStack(alignment: .top, spacing: 6) {
                LoopStep(symbol: "highlighter", title: "칠하기", text: "핵심이랑 정의는\n칠하면 카드가 돼요")
                LoopArrow()
                LoopStep(symbol: "eye.slash", title: "가리기", text: "R을 누르면\n칠한 곳이 가려져요")
                LoopArrow()
                LoopStep(symbol: "brain.head.profile", title: "떠올리기", text: "먼저 떠올려 보고\n눌러서 확인해요")
                LoopArrow()
                LoopStep(symbol: "calendar.badge.clock", title: "복습", text: "까먹을 때쯤\n카드가 다시 나와요")
            }
            Text("필기는 PDF 파일에 저장돼서 다른 앱에서 열어도 보여요.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(28)
    }

    private var start: some View {
        VStack(spacing: 16) {
            Image(systemName: "hand.point.up.left.and.text")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
            Text("한번 직접 해 볼까요?").font(.largeTitle.bold())
            Text("연습용 PDF를 열어 드릴게요. 왼쪽 아래 안내대로 따라 하면 돼요.\n3분 정도 걸려요.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
            Text("나중에 하고 싶으면 도움말 메뉴에서 열 수 있어요")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(32)
    }
}

private struct LoopStep: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)
                .frame(width: 58, height: 58)
                .background(Circle().fill(Color.accentColor.opacity(0.12)))
            Text(title).font(.headline)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: 112)
    }
}

private struct LoopArrow: View {
    var body: some View {
        Image(systemName: "arrow.right")
            .foregroundStyle(.tertiary)
            .padding(.top, 22)
    }
}
