import EngramCore
import EngramLibrary
import EngramViews
import PDFKit
import SwiftUI
import UIKit

/// 문서 화면: 손가락으로 넘기고, Apple Pencil 로 칠하고 영역을 잡는다.
/// 도구: 형광펜(핵심·정의 색은 빈칸 카드) · 지우개 · 가리개 · 문제 · 질문. 펜슬을 두 번 톡 치면 형광펜 ↔ 지우개.
/// 가리기 모드에서는 칠한 곳이 덮이고, 손가락으로 톡 쳐서 떠올린 다음 확인한다.
struct PadReaderScreen: View {
    @StateObject private var model: PadReaderModel
    @State private var coverText = ""

    init(doc: DocumentRecord) {
        _model = StateObject(wrappedValue: PadReaderModel(doc: doc))
    }

    var body: some View {
        Group {
            if model.document != nil {
                PadPDFView(model: model)
                    .ignoresSafeArea(edges: .bottom)
            } else if model.failed {
                ContentUnavailableView("PDF를 열 수 없어요", systemImage: "doc.questionmark",
                                       description: Text("파일이 지워졌거나 iCloud에서 아직 받지 못했어요."))
            } else {
                ProgressView(model.waiting ? "iCloud에서 받는 중…" : "여는 중…")
            }
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("도구", selection: $model.tool) {
                    ForEach(PadReaderModel.Tool.allCases) { t in
                        Image(systemName: t.symbol).tag(t).accessibilityLabel(t.label)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if model.tool == .highlight { MarkChooser(mark: $model.mark) }
                Button {
                    model.recallMode.toggle()
                } label: {
                    Label("가리기", systemImage: model.recallMode ? "eye.slash.fill" : "eye.slash")
                }
                Menu {
                    Button {
                        coverText = model.currentSummary
                        model.covering = true
                    } label: {
                        Label("덮고 떠올려 쓰기", systemImage: "rectangle.and.pencil.and.ellipsis")
                    }
                    Button {
                        model.openSuggestions()
                    } label: {
                        Label("카드 후보 보기", systemImage: "text.badge.star")
                    }
                    if model.recallMode {
                        Button {
                            model.hideAll()
                        } label: {
                            Label("모두 다시 가리기", systemImage: "arrow.counterclockwise")
                        }
                    }
                } label: {
                    Label("더 보기", systemImage: "ellipsis.circle")
                }
                Button {
                    model.undoLast()
                } label: {
                    Label("되돌리기", systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.canUndo)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let toast = model.toast {
                    Text(toast)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .transition(.opacity)
                }
                if model.recallPrompt != nil {
                    RecallPromptBar(onForgot: { model.rateRecall(.again) },
                                    onRemembered: { model.rateRecall(.good) },
                                    onSkip: { model.recallPrompt = nil })
                }
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(.bottom, 16)
            .animation(.easeOut(duration: 0.15), value: model.toast)
            .animation(.easeOut(duration: 0.15), value: model.recallPrompt)
        }
        .sheet(item: $model.pendingQuestion) { pending in
            QuestionSheet(question: pending.question, answer: pending.answer, rubric: pending.rubric,
                          steps: pending.steps, isEditing: pending.editingID != nil,
                          onDelete: pending.editingID == nil ? nil : { model.deleteQuestion(pending) }) { q, a, shape in
                model.saveQuestion(q, answer: a, shape: shape, for: pending)
            }
        }
        .sheet(item: $model.pendingProblem) { pending in
            ProblemSheet(docID: model.docID, pending: pending) { draft, pickSolution in
                model.createProblem(pending, draft: draft, pickSolution: pickSolution)
            }
        }
        .sheet(item: $model.recallCheck) { check in
            RecallCheckSheet(check: check) { remembered, _ in
                model.finishRecallCheck(check, remembered: remembered)
            }
        }
        .sheet(isPresented: $model.showingSuggestions) {
            CardSuggestionsSheet(controller: model) {
                model.showingSuggestions = false
                NotificationCenter.default.post(name: PadRootView.openSettings, object: nil)
            }
        }
        .fullScreenCover(isPresented: $model.covering) {
            PadCoverSheet(page: model.currentPage, text: $coverText) { check in
                model.finishCover(summary: coverText, check: check)
            }
        }
        .onDisappear { model.close() }
    }

    private var hint: String {
        if model.recallMode {
            return "가린 곳 \(model.hiddenCount)개 · 떠올려 본 다음 손가락으로 톡 쳐서 확인하세요"
        }
        if model.tool == .problem, model.solutionTarget != nil { return "풀이나 해설 부분을 펜슬로 네모로 그어 주세요" }
        if model.tool == .highlight {
            return "\(model.tool.hint) · \(model.mark.label) 색은 \(model.mark.makesCard ? "빈칸 카드가 돼요" : "표시만 해요")"
        }
        return model.tool.hint
    }
}

/// 덮고 떠올려 쓰기: 쪽을 덮은 채 이 쪽에서 배운 것을 내 말로 쓴다 (펜슬로 쓰면 글자로 바뀐다).
/// 다 쓰면 칠한 것과 견줘서 놓친 것을 고른다.
struct PadCoverSheet: View {
    let page: Int
    @Binding var text: String
    let onFinish: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("p.\(page + 1)을 덮었어요. 보지 않고 떠올린 것을 내 말로 써 보세요.")
                    .font(.headline)
                Text("보면서 정리하면 아는 느낌만 생겨요. 펜슬로 써도 글자로 바뀌어요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .focused($focused)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
            }
            .padding(24)
            .navigationTitle("덮고 떠올려 쓰기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("덮개 걷기") { onFinish(false) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("다 썼어요 · 비교하기") { onFinish(true) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}

/// 형광펜 색 (의미): 핵심 · 정의 · 예시 · 모르겠음
struct MarkChooser: View {
    @Binding var mark: Mark

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Mark.allCases) { m in
                Button {
                    mark = m
                } label: {
                    // 색과 함께 모양으로도 구별한다 (핵심 별, 정의 책, 예시 전구, 모르겠음 물음표)
                    Circle()
                        .fill(Color(uiColor: PlatformColor(m.solidRGBA)))
                        .frame(width: 22, height: 22)
                        .overlay {
                            Image(systemName: m.symbol)
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                        .overlay(Circle().strokeBorder(Color.primary, lineWidth: mark == m ? 2.5 : 0))
                }
                .accessibilityLabel("형광펜 \(m.label)")
                .accessibilityHint(m.hint)
                .accessibilityAddTraits(mark == m ? .isSelected : [])
                .help(m.hint)
            }
        }
    }
}

struct PadPDFView: UIViewRepresentable {
    @ObservedObject var model: PadReaderModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = model.document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        context.coordinator.attach(to: view)
        if let page = model.document?.page(at: model.startPage) {
            DispatchQueue.main.async { view.go(to: page) }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== model.document { view.document = model.document }
        if let index = model.jump {
            DispatchQueue.main.async {
                model.jump = nil
                if let page = view.document?.page(at: index) { view.go(to: page) }
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
        let model: PadReaderModel
        weak var view: PDFView?
        private var start: (page: PDFPage, point: CGPoint)?

        init(model: PadReaderModel) {
            self.model = model
        }

        func attach(to view: PDFView) {
            self.view = view
            let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)

            let drag = UIPanGestureRecognizer(target: self, action: #selector(pencilDrag(_:)))
            drag.allowedTouchTypes = [pencil]
            drag.maximumNumberOfTouches = 1
            drag.delegate = self
            view.addGestureRecognizer(drag)

            let tap = UITapGestureRecognizer(target: self, action: #selector(pencilTap(_:)))
            tap.allowedTouchTypes = [pencil]
            view.addGestureRecognizer(tap)

            let finger = UITapGestureRecognizer(target: self, action: #selector(fingerTap(_:)))
            finger.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            finger.cancelsTouchesInView = false
            view.addGestureRecognizer(finger)

            let interaction = UIPencilInteraction()
            interaction.delegate = self
            view.addInteraction(interaction)

            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)),
                                                   name: .PDFViewPageChanged, object: view)
            // 손가락으로만 넘기게 한다 (펜슬로 그으면 칠하기)
            DispatchQueue.main.async { [weak view] in
                if let view { Self.fingerOnlyScrolling(in: view) }
            }
        }

        private static func fingerOnlyScrolling(in root: UIView) {
            for sub in root.subviews {
                if let scroll = sub as? UIScrollView {
                    scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
                }
                fingerOnlyScrolling(in: sub)
            }
        }

        @objc private func pageChanged(_ note: Notification) {
            guard let view, let page = view.currentPage, let doc = view.document else { return }
            model.pageChanged(to: doc.index(for: page))
        }

        @objc private func pencilDrag(_ g: UIPanGestureRecognizer) {
            guard let view, let doc = view.document else { return }
            let p = g.location(in: view)
            switch g.state {
            case .began:
                guard let page = view.page(for: p, nearest: true) else { return }
                start = (page, view.convert(p, to: page))
                if model.tool == .eraser { model.erase(at: view.convert(p, to: page), on: page) }
            case .changed:
                guard let start, let page = view.page(for: p, nearest: true) else { return }
                let point = view.convert(p, to: page)
                switch model.tool {
                case .highlight:
                    let sel = doc.selection(from: start.page, at: start.point, to: page, at: point)
                    sel?.color = PlatformColor(model.mark.highlightRGBA)
                    view.setCurrentSelection(sel, animate: false)
                case .eraser:
                    model.erase(at: point, on: page)
                case .occlusion, .problem:
                    // 영역은 시작한 쪽 안에서만
                    model.updateLiveRect(from: start.point, to: view.convert(p, to: start.page), on: start.page)
                case .question:
                    break
                }
            case .ended:
                if model.tool == .highlight, let sel = view.currentSelection {
                    model.highlight(sel)
                } else if model.tool.drawsRect, let start {
                    model.commitRect(from: start.point, to: view.convert(p, to: start.page), on: start.page)
                }
                view.clearSelection()
                start = nil
            default:
                if model.tool.drawsRect, let start {
                    model.commitRect(from: start.point, to: start.point, on: start.page)
                }
                view.clearSelection()
                start = nil
            }
        }

        @objc private func pencilTap(_ g: UITapGestureRecognizer) {
            guard let view else { return }
            let p = g.location(in: view)
            guard let page = view.page(for: p, nearest: true) else { return }
            let point = view.convert(p, to: page)
            if model.recallMode, model.toggleMask(at: point, on: page) { return }
            switch model.tool {
            case .eraser: model.erase(at: point, on: page)
            case .question: model.tapQuestion(at: point, on: page)
            default: break
            }
        }

        /// 가리기 모드: 손가락으로 가림막을 톡
        @objc private func fingerTap(_ g: UITapGestureRecognizer) {
            guard model.recallMode, let view else { return }
            let p = g.location(in: view)
            guard let page = view.page(for: p, nearest: true) else { return }
            model.toggleMask(at: view.convert(p, to: page), on: page)
        }

        // 펜슬 두 번 톡: 형광펜 ↔ 지우개
        @available(iOS, deprecated: 17.5)
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            model.toggleTool()
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            model.toggleTool()
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }
    }
}
