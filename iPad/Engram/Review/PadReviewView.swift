import EngramCore
import EngramLibrary
import PDFKit
import PencilKit
import SwiftUI
import UIKit

/// 복습: 먼저 떠올리고(펜슬로 연습장에 써 봐도 좋다), 정답을 본 다음 스스로 평가한다.
/// 일정은 맥과 같은 FSRS-6 이고, 기록은 iCloud 로 맥과 합쳐진다. 펜슬 두 번 톡 = 정답 보기.
struct PadReviewView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var settings: StudySettings

    @State private var queue: [UUID] = []
    @State private var revealed = false
    @State private var shownAt = Date()
    @State private var reviewed = 0
    @State private var drawing = PKDrawing()
    @State private var started = false
    /// 그려서 떠올리는 중인 카드
    @State private var sketching: Card?

    private var current: Card? { queue.first.flatMap { store.card(id: $0) } }

    var body: some View {
        Group {
            if let card = current {
                session(card)
            } else {
                done
            }
        }
        .navigationTitle("복습")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !started { rebuild() } }
        .fullScreenCover(item: $sketching) { card in
            SketchRecallView(card: card, onFinish: {
                sketching = nil
                reveal()
            }, onCancel: { sketching = nil })
        }
    }

    private func rebuild() {
        started = true
        let due = store.dueCards()
        let ordered = ReviewQueue.build(due, subject: { store.activeSubject(ofDoc: $0) }, order: settings.reviewOrder,
                                        rank: ReviewQueue.documentRank(store))
        queue = ordered.map(\.id)
        next()
    }

    private func next() {
        revealed = false
        drawing = PKDrawing()
        shownAt = Date()
    }

    // MARK: 화면

    private var done: some View {
        ContentUnavailableView {
            Label(reviewed > 0 ? "오늘 복습을 마쳤어요" : "지금 복습할 카드가 없어요", systemImage: "checkmark.circle")
        } description: {
            if let next = store.nextDue {
                Text("다음 복습: \(Scheduler.label(from: Date(), to: next)) 뒤")
            } else {
                Text("문서를 열고 Apple Pencil로 핵심이나 정의를 칠하면 빈칸 카드가 생겨요.")
            }
        } actions: {
            Button("다시 확인") { rebuild() }
        }
    }

    private func session(_ card: Card) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(store.document(card.docID)?.title ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("남은 카드 \(queue.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    front(card)
                    if revealed { back(card) }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }

            ScratchPad(drawing: $drawing, onDoubleTap: { if !revealed { reveal() } })
                .frame(height: revealed ? 120 : 220)
                .background(Color(uiColor: .secondarySystemBackground))
                .overlay(alignment: .topLeading) {
                    Text(drawing.strokes.isEmpty ? "연습장 — 펜슬로 답을 써 보세요 (펜슬 두 번 톡: 정답 보기)" : "")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                }
                .animation(.easeOut(duration: 0.2), value: revealed)

            controls(card)
                .padding(16)
        }
    }

    @ViewBuilder
    private func front(_ card: Card) -> some View {
        if card.problem != nil {
            // 문제 카드: 문제 영역을 가리지 않고 보여 준다. 채점은 맥처럼 번호를 고르지 않고 스스로 한다 (v0.12 에서 맥과 같게).
            VStack(alignment: .leading, spacing: 6) {
                Label("문제", systemImage: CardVariant.problem.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                PageSnippet(card: card, masked: false, tight: true)
                    .frame(maxHeight: 420)
            }
        } else {
            plainFront(card)
        }
    }

    @ViewBuilder
    private func plainFront(_ card: Card) -> some View {
        switch card.kind {
        case .cloze:
            Text(card.prompt.isEmpty ? "［ ? ］" : TextContext.clozeFront(card))
                .font(.title3)
                .lineSpacing(5)
        case .question:
            Text(card.prompt).font(.title3.weight(.semibold))
        case .occlusion:
            PageSnippet(card: card, masked: !revealed)
                .frame(maxHeight: 360)
            if !revealed, SketchRegion.canSketch(card) {
                sketchPrompt(card)
            }
        }
    }

    /// 그림을 가린 카드: 기억해서 그려 보기를 권한다 (안내가 있는 카드는 더 앞세운다)
    @ViewBuilder
    private func sketchPrompt(_ card: Card) -> some View {
        let guided = card.sketch?.isEmpty == false
        VStack(alignment: .leading, spacing: 6) {
            if guided, let guide = card.sketch {
                Label(guide, systemImage: "pencil.and.scribble")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if guided {
                Button {
                    sketching = card
                } label: {
                    Label("그려서 떠올리기", systemImage: "pencil.and.scribble")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    sketching = card
                } label: {
                    Label("그려서 떠올리기", systemImage: "pencil.and.scribble")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func back(_ card: Card) -> some View {
        Divider()
        if let spec = card.problem {
            Text("정답: \(spec.answerKind == .selfCheck ? card.answer : spec.answerText)").font(.title3.weight(.semibold))
            if let page = spec.solutionPage, let rect = spec.solutionRect {
                PageSnippet(card: card, masked: false, pageIndex: page, rect: rect, tight: true)
                    .frame(maxHeight: 300)
            }
        } else {
            plainBack(card)
        }
        if let note = card.note, !note.isEmpty {
            Label(note, systemImage: "text.bubble")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func plainBack(_ card: Card) -> some View {
        switch card.kind {
        case .cloze:
            Text(highlighted(card))
                .font(.title3)
                .lineSpacing(5)
        case .question:
            Text(card.answer).font(.title3)
        case .occlusion:
            EmptyView()
        }
        if card.kind != .occlusion, card.rect != nil {
            PageSnippet(card: card, masked: false)
                .frame(maxHeight: 220)
        }
    }

    /// 정답 낱말을 문장 안에서 굵게
    private func highlighted(_ card: Card) -> AttributedString {
        var text = AttributedString(card.prompt.isEmpty ? card.answer : card.prompt)
        if let range = text.range(of: card.answer) {
            text[range].font = .title3.weight(.bold)
            text[range].foregroundColor = Color(uiColor: PlatformColor(card.tintRGBA))
        }
        return text
    }

    @ViewBuilder
    private func controls(_ card: Card) -> some View {
        if !revealed {
            Button {
                reveal()
            } label: {
                Text("정답 보기").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else {
            let ratings: [Rating] = settings.twoButtons ? [.again, .good] : Rating.allCases
            HStack(spacing: 10) {
                ForEach(ratings) { r in
                    Button {
                        rate(card, r)
                    } label: {
                        VStack(spacing: 2) {
                            Text(settings.twoButtons && r == .good ? "알았어요" : r.label)
                                .font(.headline)
                            Text(Scheduler.label(from: Date(), to: Scheduler.next(card, r).due))
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(r.color)
                    .controlSize(.large)
                }
            }
        }
    }

    // MARK: 동작

    private func reveal() {
        revealed = true
    }

    private func rate(_ card: Card, _ rating: Rating) {
        let now = Date()
        var updated = card
        let wasNew = card.srs.phase == .new
        updated.srs = Scheduler.next(card, rating, now: now)
        store.updateCard(updated)
        if wasNew { store.logNewIntroduced(docID: card.docID, at: now) }
        store.logReview(card, rating: rating, seconds: min(now.timeIntervalSince(shownAt), 300), kind: .review, at: now)
        reviewed += 1
        queue.removeFirst()
        // 몇 분 뒤 다시 나올 카드는 이번 복습 안에서 조금 뒤에 한 번 더
        if updated.srs.due.timeIntervalSince(now) < 20 * 60 {
            queue.insert(updated.id, at: min(queue.count, 4))
        }
        next()
    }
}

/// 펜슬로 답을 써 보는 연습장. 손가락으로는 쓰지 않는다 (스크롤과 헷갈리지 않게).
struct ScratchPad: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var onDoubleTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .pencilOnly
        canvas.tool = PKInkingTool(.pen, color: .label, width: 3)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.delegate = context.coordinator
        let interaction = UIPencilInteraction()
        interaction.delegate = context.coordinator
        canvas.addInteraction(interaction)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if canvas.drawing != drawing { canvas.drawing = drawing }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate {
        var parent: ScratchPad

        init(_ parent: ScratchPad) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            if parent.drawing != canvas.drawing { parent.drawing = canvas.drawing }
        }

        @available(iOS, deprecated: 17.5)
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            parent.onDoubleTap()
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            parent.onDoubleTap()
        }
    }
}

/// 카드가 있는 페이지 일부 (가리개 카드는 가린 채로)
struct PageSnippet: View {
    let card: Card
    let masked: Bool
    /// 카드가 아닌 다른 영역 (문제 카드의 풀이)
    var pageIndex: Int? = nil
    var rect: CGRect? = nil
    /// 영역만 꼭 맞게 (문제 카드)
    var tight = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task(id: "\(card.id)-\(masked)-\(pageIndex ?? -1)") { image = render() }
    }

    private func render() -> UIImage? {
        guard let page = Self.page(card.docID, index: pageIndex ?? card.page) else { return nil }
        let box = page.bounds(for: .cropBox)
        // 카드 주변만 (없으면 페이지 위쪽)
        var area = box
        if let r = rect ?? card.rect, !r.isNull {
            if tight {
                area = SketchRegion.area(card: r, page: box)
            } else {
                area = r.insetBy(dx: -max(160, box.width * 0.2), dy: -90).intersection(box)
                area.origin.x = box.minX
                area.size.width = box.width
            }
            if area.isNull || area.width < 4 || area.height < 4 { area = box }
        }
        let mask = masked && card.kind == .occlusion && card.problem == nil ? card.rect : nil
        return Self.render(page, area: area, mask: mask)
    }

    /// 문서의 한 쪽 (iCloud 사본을 조정해서 읽는다)
    static func page(_ docID: UUID, index: Int) -> PDFPage? {
        let store = Store.shared
        guard let doc = store.document(docID), let url = store.resolvedURL(for: doc),
              let data = CloudSync.coordinatedRead(url), let pdf = PDFDocument(data: data) else { return nil }
        return pdf.page(at: index)
    }

    /// 쪽의 area 부분을 그림으로. mask 가 있으면 그 자리를 가리개 색으로 덮는다.
    static func render(_ page: PDFPage, area: CGRect, mask: CGRect?) -> UIImage? {
        let scale: CGFloat = 2
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: area.width * scale, height: area.height * scale))
        return renderer.image { ctx in
            let cg = ctx.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(origin: .zero, size: CGSize(width: area.width * scale, height: area.height * scale)))
            cg.saveGState()
            cg.translateBy(x: 0, y: area.height * scale)
            cg.scaleBy(x: scale, y: -scale)
            cg.translateBy(x: -area.minX, y: -area.minY)
            page.draw(with: .cropBox, to: cg)
            if let mask {
                cg.setFillColor(PlatformColor(ThemeColors.occlusion).cgColor)
                cg.fill(mask)
            }
            cg.restoreGState()
        }
    }
}
