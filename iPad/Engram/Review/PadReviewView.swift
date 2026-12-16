import EngramCore
import EngramLibrary
import EngramViews
import PDFKit
import PencilKit
import SwiftUI
import UIKit

/// 복습: 먼저 떠올리고(펜슬로 연습장에 써 봐도 좋다), 정답을 본 다음 스스로 평가한다.
/// 문제 카드는 번호를 고르거나 답을 써서 채점하고, 서술형은 써 본 답에 빠진 요소를, 순서 카드는 단계를 맞춘다 (맥과 같다).
/// 일정은 맥과 같은 FSRS-6 이고, 기록은 iCloud 로 맥과 합쳐진다. 펜슬 두 번 톡 = 정답 보기.
/// 연습장에 쓴 짧은 답은 기기 안에서 글자로 읽어 정답과 견주고 평가 단추를 미리 골라 둔다 (v0.12).
/// iPhone 에서는 연습장 없이 떠올리고 평가한다.
struct PadReviewView: View {
    enum Mode: Hashable {
        /// 오늘 복습할 카드
        case due
        /// 두 번 이상 틀린 문제 다시 풀기 (일정은 그대로)
        case mistakes
        /// 고른 카드만 몰아서 다시 풀기 (공부 기록 달력에서, 일정은 그대로)
        case cards([UUID], String)
    }

    var mode: Mode = .due
    /// 이 카드들만 (iPhone 오늘 화면의 10분 복습 등). nil 이면 모드대로.
    var limit: Int? = nil

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var settings: StudySettings
    @EnvironmentObject private var focus: FocusFilter

    @State private var queue: [UUID] = []
    @State private var revealed = false
    @State private var shownAt = Date()
    @State private var reviewed = 0
    @State private var drawing = PKDrawing()
    @State private var started = false
    /// 그려서 떠올리는 중인 카드
    @State private var sketching: Card?
    // 문제·서술형·순서
    @State private var chosen: Set<Int> = []
    @State private var typed = ""
    @State private var problemResult: Bool?
    @State private var mistake: MistakeReason?
    @State private var parsons: [String] = []
    // 연습장에 쓴 손글씨를 읽어 정답과 견준 결과
    @State private var handwriting: HandwrittenAnswer.Result?
    @State private var readingInk = false

    private var current: Card? { queue.first.flatMap { store.card(id: $0) } }
    private var cram: Bool { mode != .due }
    /// iPhone 에는 펜슬이 없어 연습장·그려서 떠올리기를 뺀다
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        Group {
            if let card = current {
                session(card)
            } else {
                done
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !started { rebuild() } }
        .fullScreenCover(item: $sketching) { card in
            SketchRecallView(card: card, onFinish: {
                sketching = nil
                reveal()
            }, onCancel: { sketching = nil })
        }
    }

    private var title: String {
        switch mode {
        case .due: return "복습"
        case .mistakes: return "틀린 문제 다시 풀기"
        case .cards(_, let t): return t
        }
    }

    private func rebuild() {
        started = true
        reviewed = 0
        var cards: [Card]
        switch mode {
        case .due:
            // 집중 모드 필터가 있으면 고른 폴더 것만
            let due = store.dueCards(scope: focus.scope(in: store))
            cards = ReviewQueue.build(due, subject: { store.activeSubject(ofDoc: $0) }, order: settings.reviewOrder,
                                      rank: ReviewQueue.documentRank(store))
        case .mistakes:
            // 같은 유형이 이어지지 않게 섞는다 (섞어서 연습)
            cards = Interleave.order(ProblemReview.repeatedMisses(cards: store.realCards, log: store.reviewLog),
                                     key: ProblemReview.topicKey)
        case .cards(let ids, _):
            cards = ids.compactMap { store.card(id: $0) }
        }
        if let limit { cards = Array(cards.prefix(limit)) }
        queue = cards.map(\.id)
        next()
    }

    private func next() {
        revealed = false
        drawing = PKDrawing()
        shownAt = Date()
        chosen = []
        typed = ""
        problemResult = nil
        mistake = nil
        handwriting = nil
        readingInk = false
        if let card = current, card.variant == .sequence, let steps = card.steps {
            parsons = ParsonsBoard.shuffled(steps)
        } else {
            parsons = []
        }
    }

    // MARK: 화면

    private var done: some View {
        ContentUnavailableView {
            Label(doneTitle, systemImage: "checkmark.circle")
        } description: {
            if mode == .mistakes {
                Text(reviewed > 0 ? "틀린 문제는 일정에 따라 다시 나와요." : "두 번 이상 틀린 문제가 생기면 여기 모여요.")
            } else if case .cards = mode {
                Text("몰아서 푼 것은 복습 일정을 바꾸지 않아요.")
            } else if let next = store.nextDue {
                Text("다음 복습: \(Scheduler.label(from: Date(), to: next)) 뒤")
            } else {
                Text("문서를 열고 Apple Pencil로 핵심이나 정의를 칠하면 빈칸 카드가 생겨요.")
            }
        } actions: {
            Button("다시 확인") { rebuild() }
        }
    }

    private var doneTitle: String {
        if mode == .mistakes { return reviewed > 0 ? "틀린 문제를 다 풀었어요" : "다시 풀 문제가 없어요" }
        if case .cards = mode { return "다 풀었어요" }
        return reviewed > 0 ? "오늘 복습을 마쳤어요" : "지금 복습할 카드가 없어요"
    }

    /// 연습장 대신 입력을 받는 카드 (번호·단답·서술형·순서)
    private func usesInput(_ card: Card) -> Bool {
        if let spec = card.problem { return spec.answerKind != .selfCheck }
        return card.variant == .essay || card.variant == .sequence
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
                    input(card)
                    if revealed { back(card) }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }

            if !usesInput(card) && !isPhone {
                ScratchPad(drawing: $drawing, onDoubleTap: { if !revealed { reveal() } })
                    .frame(height: revealed ? 120 : 220)
                    .background(Color(uiColor: .secondarySystemBackground))
                    .overlay(alignment: .topLeading) {
                        Text(drawing.strokes.isEmpty ? "연습장 — 펜슬로 답을 써 보세요. 짧은 답은 정답과 견줘 줘요 (펜슬 두 번 톡: 정답 보기)" : "")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                    .animation(.easeOut(duration: 0.2), value: revealed)
            }

            controls(card)
                .padding(16)
        }
    }

    @ViewBuilder
    private func front(_ card: Card) -> some View {
        if card.problem != nil {
            ProblemFace(card: card)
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
            if !revealed, !isPhone, SketchRegion.canSketch(card) {
                sketchPrompt(card)
            }
        }
    }

    /// 문제 번호·단답, 서술형 답, 순서 맞추기 (펜슬로 쓰면 글자로 바뀐다)
    @ViewBuilder
    private func input(_ card: Card) -> some View {
        if let spec = card.problem {
            switch spec.answerKind {
            case .choice where !revealed:
                VStack(alignment: .leading, spacing: 8) {
                    ChoicePad(options: spec.options, multiple: (spec.choices ?? []).count > 1, chosen: $chosen,
                              shortcuts: false)
                    if (spec.choices ?? []).count > 1 {
                        Text("정답이 \((spec.choices ?? []).count)개예요. 모두 고르세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            case .short where !revealed:
                TextField("답을 써 보세요", text: $typed)
                    .font(.title3)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
                    .onSubmit(grade)
            case .selfCheck where !revealed:
                Label("연습장이나 종이에 끝까지 풀어 보세요. 다 풀면 정답과 풀이를 보고 스스로 채점해요.",
                      systemImage: "pencil.and.outline")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            default:
                EmptyView()
            }
        } else if card.variant == .essay {
            VStack(alignment: .leading, spacing: 6) {
                Text("핵심 요소를 넣어 답을 써 보세요").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $typed)
                    .frame(minHeight: 140)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
                    .disabled(revealed)
            }
        } else if card.variant == .sequence, let steps = card.steps {
            ParsonsBoard(lines: $parsons, solution: steps, locked: revealed, monospaced: false)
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
            ProblemResultView(card: card, spec: spec, correct: problemResult, typed: typed, chosen: $chosen)
            if problemResult != true {
                MistakePicker(reason: $mistake)
            }
        } else {
            plainBack(card)
            if readingInk || handwriting != nil { handwritingRow }
        }
        if card.variant == .essay {
            RubricCheck(typed: typed, elements: card.rubric ?? [])
        }
        if wantsFeedback(card) {
            AnswerFeedbackBox(question: card.prompt, answer: feedbackAnswer(card), attempt: typed)
                .id(card.id)
        }
        if let note = card.note, !note.isEmpty {
            NoteBox(title: "지난번에 남긴 설명", text: note)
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
            if card.variant != .sequence { Text(card.answer).font(.title3) }
        case .occlusion:
            EmptyView()
        }
        if card.kind != .occlusion, card.rect != nil {
            PageSnippet(card: card, masked: false)
                .frame(maxHeight: 220)
        }
    }

    /// 손글씨로 쓴 답을 읽은 결과
    private var handwritingRow: some View {
        HStack(spacing: 10) {
            if let h = handwriting {
                Image(systemName: h.verdict == .match ? "checkmark.circle.fill"
                      : h.verdict == .close ? "questionmark.circle.fill" : "xmark.circle")
                    .font(.title3)
                    .foregroundStyle(h.verdict == .match ? Color.green : h.verdict == .close ? Color.orange : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.verdict.label).font(.callout.weight(.semibold))
                    if !h.read.isEmpty {
                        Text("읽은 손글씨: \(h.read)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                ProgressView()
                Text("손글씨를 읽는 중…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
    }

    /// 서술형 답을 직접 써 봤을 때만 빠진 점을 짚어 준다
    private func wantsFeedback(_ card: Card) -> Bool {
        card.variant == .essay && typed.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    private func feedbackAnswer(_ card: Card) -> String {
        let rubric = card.rubric ?? []
        return rubric.isEmpty ? card.answer : card.answer + "\n채점 기준: " + rubric.joined(separator: ", ")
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

    /// 채점·순서에 따라 먼저 눌러 둘 평가 (고를 수 있다)
    private func suggested(_ card: Card) -> Rating? {
        if card.problem != nil, let r = problemResult { return r ? .good : .again }
        if card.variant == .sequence, let steps = card.steps { return SequenceCheck.suggestedRating(parsons, solution: steps) }
        if card.variant == .essay, let rubric = card.rubric, !rubric.isEmpty {
            let matched = Rubric.matches(answer: typed, elements: rubric).filter { $0 }.count
            return Rubric.suggestedRating(matched: matched, total: rubric.count)
        }
        if let h = handwriting { return HandwrittenAnswer.suggestedRating(h.verdict) }
        return nil
    }

    @ViewBuilder
    private func controls(_ card: Card) -> some View {
        if !revealed {
            Button {
                if card.problem != nil { grade() } else { reveal() }
            } label: {
                Text(card.problem.map { $0.answerKind == .selfCheck ? "정답과 풀이 보기" : "채점하기" } ?? "정답 보기")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(card.problem?.answerKind == .choice && chosen.isEmpty)
        } else {
            let ratings: [Rating] = settings.twoButtons ? [.again, .good] : Rating.allCases
            let hint = suggested(card)
            HStack(spacing: 10) {
                ForEach(ratings) { r in
                    Button {
                        rate(card, r)
                    } label: {
                        VStack(spacing: 2) {
                            Text(settings.twoButtons && r == .good ? "알았어요" : r.label)
                                .font(.headline)
                            Text(cram ? (r == .again ? "또 틀림" : "맞힘")
                                 : Scheduler.label(from: Date(), to: Scheduler.next(card, r).due))
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(r.color)
                    .controlSize(.large)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(r.color, lineWidth: hint == r ? 2 : 0))
                }
            }
        }
    }

    // MARK: 동작

    private func grade() {
        guard let card = current, let spec = card.problem else { return }
        problemResult = spec.grade(chosen: chosen, typed: typed)
        reveal()
    }

    private func reveal() {
        revealed = true
        readHandwriting()
    }

    /// 연습장에 짧은 답을 써 봤으면 글자로 읽어 정답과 견준다 (기기 안에서, 평가는 사람이 한다)
    private func readHandwriting() {
        guard let card = current, !isPhone, !usesInput(card), card.kind != .occlusion, card.problem == nil,
              !drawing.strokes.isEmpty else { return }
        let answer = ShortAnswer.normalize(card.answer)
        guard !answer.isEmpty, answer.count <= 20 else { return }
        let id = card.id
        let ink = drawing
        readingInk = true
        Task { @MainActor in
            let candidates = await HandwritingReader.read(ink)
            guard current?.id == id, revealed else { return }
            readingInk = false
            handwriting = HandwrittenAnswer.check(candidates: candidates, answer: card.answer)
        }
    }

    private func rate(_ card: Card, _ rating: Rating) {
        let now = Date()
        let seconds = min(now.timeIntervalSince(shownAt), 300)
        let miss: MistakeReason? = card.problem != nil && rating == .again ? mistake : nil
        reviewed += 1
        queue.removeFirst()
        if cram {
            // 틀린 문제 다시 풀기: 일정은 그대로 두고 기록만 남긴다
            store.logReview(card, rating: rating, seconds: seconds, kind: .cram, mistake: miss, at: now)
            next()
            return
        }
        var updated = card
        let wasNew = card.srs.phase == .new
        updated.srs = Scheduler.next(card, rating, now: now)
        store.updateCard(updated)
        if wasNew { store.logNewIntroduced(docID: card.docID, at: now) }
        store.logReview(card, rating: rating, seconds: seconds, kind: .review, mistake: miss, at: now)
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

/// 공통 화면(문제 카드·문제 만들기)이 쓰는 쪽 영역 그림. 문서는 몇 개만 들고 있는다.
enum PadPageImages {
    private static var docs: [UUID: PDFDocument] = [:]
    private static var order: [UUID] = []
    private static let images = NSCache<NSString, UIImage>()

    static func region(docID: UUID, page index: Int, rect: CGRect) -> UIImage? {
        let key = "\(docID.uuidString)-\(index)-\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let page = document(docID)?.page(at: index) else { return nil }
        let area = SketchRegion.area(card: rect, page: page.bounds(for: .cropBox))
        guard let image = PageSnippet.render(page, area: area, mask: nil) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }

    /// 문서를 바꾸면 (다른 기기에서 받은 판) 다시 읽게 비운다
    static func reset() {
        docs.removeAll()
        order.removeAll()
        images.removeAllObjects()
    }

    private static func document(_ id: UUID) -> PDFDocument? {
        if let d = docs[id] { return d }
        let store = Store.shared
        guard let rec = store.document(id), let url = store.resolvedURL(for: rec),
              let data = CloudSync.coordinatedRead(url), let d = PDFDocument(data: data) else { return nil }
        docs[id] = d
        order.append(id)
        if order.count > 4 { docs[order.removeFirst()] = nil }
        return d
    }
}
