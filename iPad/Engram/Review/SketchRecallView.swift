import EngramCore
import EngramLibrary
import PDFKit
import PencilKit
import SwiftUI
import UIKit

/// 그려서 떠올리기: 가려진 그림을 기억해서 그리고, 원본과 겹쳐 본 다음 평가하러 간다.
/// 그림판의 영역은 원본과 같은 비율이라, 겹쳤을 때 그린 선이 원본 자리에 맞는다 (SketchMapping).
struct SketchRecallView: View {
    let card: Card
    /// 다 그리고 평가하러 간다 (정답을 연다)
    let onFinish: () -> Void
    let onCancel: () -> Void

    @State private var drawing = PKDrawing()
    @State private var original: RegionImage?
    @State private var mapping: SketchMapping?
    @State private var canvasSize: CGSize = .zero
    @State private var comparing = false
    @State private var opacity = 0.55
    @State private var erasing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Label(card.sketch?.isEmpty == false ? card.sketch! : SketchRegion.defaultGuide, systemImage: "pencil.and.scribble")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !comparing {
                    PageSnippet(card: card, masked: true)
                        .frame(maxHeight: 150)
                        .accessibilityLabel("가린 그림 주변")
                }
                board
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                controls
            }
            .padding(20)
            .navigationTitle("그려서 떠올리기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", action: onCancel)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("평가하러 가기", action: onFinish)
                        .disabled(!comparing)
                }
            }
        }
        .task {
            original = RegionImage.load(card)
            remap()
        }
    }

    private var board: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let m = mapping {
                    if comparing, let image = original?.image {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: m.fitted.width, height: m.fitted.height)
                            .opacity(opacity)
                            .offset(x: m.fitted.minX, y: m.fitted.minY)
                            .allowsHitTesting(false)
                            .accessibilityLabel("원본 그림")
                    }
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                        .frame(width: m.fitted.width, height: m.fitted.height)
                        .offset(x: m.fitted.minX, y: m.fitted.minY)
                        .allowsHitTesting(false)
                }
                SketchCanvas(drawing: $drawing, erasing: erasing)
                if drawing.strokes.isEmpty, !comparing {
                    Text("점선 안에 가려진 그림을 기억나는 대로 그려 보세요")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { resize(to: geo.size) }
            .onChange(of: geo.size) { _, size in resize(to: size) }
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("도구", selection: $erasing) {
                Label("펜", systemImage: "pencil.tip").tag(false)
                Label("지우개", systemImage: "eraser").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Button("모두 지우기", role: .destructive) { drawing = PKDrawing() }
                .disabled(drawing.strokes.isEmpty)
            Spacer()
            if comparing {
                Label("원본", systemImage: "circle.lefthalf.filled")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                Slider(value: $opacity, in: 0.15...1)
                    .frame(maxWidth: 180)
                    .accessibilityLabel("원본 진하기")
                Button("다시 가리기") { comparing = false }
            } else {
                Button {
                    comparing = true
                } label: {
                    Label("원본과 겹쳐 보기", systemImage: "square.on.square")
                }
                .buttonStyle(.borderedProminent)
                .disabled(original == nil)
            }
        }
    }

    private func resize(to size: CGSize) {
        canvasSize = size
        remap()
    }

    /// 그림판 크기에 맞춰 다시 잡고, 이미 그린 선은 쪽의 같은 자리로 옮긴다
    private func remap() {
        guard let area = original?.area, let new = SketchMapping(region: area, canvas: canvasSize) else { return }
        if let old = mapping, old != new, !drawing.strokes.isEmpty {
            drawing = drawing.transformed(using: SketchMapping.transform(from: old, to: new))
        }
        mapping = new
    }
}

/// 그림판. 이 화면은 스크롤하지 않으니 손가락으로도 그린다.
struct SketchCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var erasing: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        canvas.tool = Self.tool(erasing: erasing)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if canvas.drawing != drawing { canvas.drawing = drawing }
        canvas.tool = Self.tool(erasing: erasing)
    }

    /// 원본(검은 글씨)과 구별되게 파란 펜
    static func tool(erasing: Bool) -> PKTool {
        erasing ? PKEraserTool(.vector) : PKInkingTool(.pen, color: .systemBlue, width: 3)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: SketchCanvas

        init(_ parent: SketchCanvas) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            if parent.drawing != canvas.drawing { parent.drawing = canvas.drawing }
        }
    }
}

/// 카드 영역의 원본 그림과 그 영역 (쪽 좌표)
struct RegionImage {
    let image: UIImage
    let area: CGRect

    static func load(_ card: Card) -> RegionImage? {
        guard let rect = card.rect, let page = PageSnippet.page(card.docID, index: card.page) else { return nil }
        let area = SketchRegion.area(card: rect, page: page.bounds(for: .cropBox))
        guard let image = PageSnippet.render(page, area: area, mask: nil) else { return nil }
        return RegionImage(image: image, area: area)
    }
}
