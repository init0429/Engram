import EngramCore
import EngramLibrary
import PDFKit
import SwiftUI
import UIKit

/// 문서 화면: 손가락으로 넘기고, Apple Pencil 로 글자 위를 그어 칠한다.
/// 핵심·정의 색으로 칠하면 그 낱말이 빈칸인 카드가 생긴다. 펜슬을 두 번 톡 치면 형광펜 ↔ 지우개.
struct PadReaderScreen: View {
    @StateObject private var model: PadReaderModel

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
                    Label("형광펜", systemImage: "highlighter").tag(PadReaderModel.Tool.highlight)
                    Label("지우개", systemImage: "eraser").tag(PadReaderModel.Tool.eraser)
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                MarkChooser(mark: $model.mark)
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
                Text(model.tool == .highlight
                     ? "펜슬로 글자 위를 그으면 칠해져요 · \(model.mark.label) 색은 \(model.mark.makesCard ? "빈칸 카드가 돼요" : "표시만 해요")"
                     : "펜슬로 형광펜을 톡 치면 카드와 함께 지워져요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(.bottom, 16)
            .animation(.easeOut(duration: 0.15), value: model.toast)
        }
        .onDisappear { model.close() }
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
                    Circle()
                        .fill(Color(uiColor: PlatformColor(m.solidRGBA)))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Color.primary, lineWidth: mark == m ? 2.5 : 0))
                }
                .accessibilityLabel(m.label)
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
                }
            case .ended:
                if model.tool == .highlight, let sel = view.currentSelection {
                    model.highlight(sel)
                }
                view.clearSelection()
                start = nil
            default:
                view.clearSelection()
                start = nil
            }
        }

        @objc private func pencilTap(_ g: UITapGestureRecognizer) {
            guard model.tool == .eraser, let view else { return }
            let p = g.location(in: view)
            guard let page = view.page(for: p, nearest: true) else { return }
            model.erase(at: view.convert(p, to: page), on: page)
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
