import CoreGraphics
import EngramCore
import Foundation
import PDFKit

#if os(macOS)
import AppKit
public typealias PlatformFont = NSFont
#else
import UIKit
public typealias PlatformFont = UIFont
#endif

// 맥 리더와 iPad 리더가 같이 쓰는 PDF 위 카드 만들기 (v0.12).
// 화면(AppKit·UIKit 뷰)은 넣지 않고, PDFKit 주석과 카드만 다룬다.

/// 모서리가 둥근 사각형 경로
public func roundedPath(_ r: CGRect, radius: CGFloat) -> CGPath {
    let rr = max(0, min(radius, r.width / 2 - 0.01, r.height / 2 - 0.01))
    return CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil)
}

// MARK: - 가림막

/// 화면에만 존재하는 임시 주석. 파일에는 절대 저장되지 않는다(저장 직전에 떼어낸다).
/// - mask: 가리기 모드에서 형광펜·가리개 영역을 덮는 판
/// - flash: 복습에서 원문으로 점프했을 때 위치를 알려주는 테두리
public final class MaskAnnotation: PDFAnnotation {
    public enum Style { case mask, flash }

    public var groupID: UUID?
    public var style: Style = .mask
    /// 가리기 모드에서 확인(공개)한 상태 — 점선 테두리만 남아 다시 누르면 가릴 수 있음을 알려 준다
    public var revealed = false

    override public func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        switch style {
        case .mask where revealed:
            let r = bounds.insetBy(dx: -1.5, dy: -1)
            context.addPath(roundedPath(r, radius: 3))
            context.setStrokeColor(color.withAlphaComponent(0.85).cgColor)
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [3, 2])
            context.strokePath()

        case .mask:
            let r = bounds.insetBy(dx: -1.2, dy: -0.6)
            context.addPath(roundedPath(r, radius: 3))
            context.setFillColor(color.cgColor)
            context.fillPath()

            // 은은한 사선 — "여기 뭔가 숨어 있다"는 시각 단서
            context.addPath(roundedPath(r, radius: 3))
            context.clip()
            context.setStrokeColor(PlatformColor.white.withAlphaComponent(0.18).cgColor)
            context.setLineWidth(1)
            var x = r.minX - r.height
            while x < r.maxX {
                context.move(to: CGPoint(x: x, y: r.minY))
                context.addLine(to: CGPoint(x: x + r.height, y: r.maxY))
                x += 5
            }
            context.strokePath()

        case .flash:
            let r = bounds.insetBy(dx: -5, dy: -5)
            context.setStrokeColor(PlatformColor.systemOrange.cgColor)
            context.setLineWidth(2.5)
            context.addPath(roundedPath(r, radius: 5))
            context.strokePath()
        }
        context.restoreGState()
    }
}

/// 가리기 모드의 가림막들. 칠한 곳·가리개를 덮고, 누르면 그 묶음을 숨김 ↔ 확인으로 뒤집는다.
/// 질문 표시와 문제 영역은 덮지 않는다.
public final class RecallMasks {
    public typealias Item = (mask: MaskAnnotation, page: PDFPage)

    public private(set) var items: [Item] = []

    public init() {}

    /// 덮을 주석이면 그 가림막
    public static func mask(for a: PDFAnnotation) -> MaskAnnotation? {
        guard !(a is MaskAnnotation), let tag = EngramTag(a.userName), tag.kind != .question,
              tag.kind != .problem else { return nil }
        let m = MaskAnnotation(bounds: a.bounds, forType: .square, withProperties: nil)
        m.groupID = tag.id
        m.color = PlatformColor(tag.mark?.solidRGBA ?? ThemeColors.occlusion)
        return m
    }

    /// 문서 전체를 다시 덮는다
    public func cover(_ document: PDFDocument) {
        removeAll()
        var added: [Item] = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for a in page.annotations {
                if let m = Self.mask(for: a) { added.append((m, page)) }
            }
        }
        for item in added { item.page.addAnnotation(item.mask) }
        items = added
    }

    /// 새로 생긴 형광펜·가리개를 바로 덮는다. 덮은 것을 돌려준다.
    @discardableResult
    public func cover(new placed: [PDFHighlights.Placed]) -> [Item] {
        var added: [Item] = []
        for it in placed {
            if let m = Self.mask(for: it.annotation) {
                it.page.addAnnotation(m)
                added.append((m, it.page))
            }
        }
        items += added
        return added
    }

    public func removeAll() { remove { _ in true } }

    public func remove(where shouldRemove: (Item) -> Bool) {
        items.removeAll { item in
            guard shouldRemove(item) else { return false }
            item.page.removeAnnotation(item.mask)
            return true
        }
    }

    /// 누른 곳의 묶음(같은 형광펜의 여러 줄)을 뒤집는다. 맞은 게 없으면 nil.
    public func toggle(at p: CGPoint, on page: PDFPage) -> (group: UUID?, revealed: Bool)? {
        guard let hit = items.last(where: { $0.page == page && $0.mask.bounds.insetBy(dx: -2, dy: -1).contains(p) }) else {
            return nil
        }
        let gid = hit.mask.groupID
        let reveal = !hit.mask.revealed
        for item in items where item.mask.groupID == gid {
            item.mask.revealed = reveal
            Self.redraw(item)
        }
        return (gid, reveal)
    }

    /// 확인했던 곳을 전부 다시 가린다
    public func hideAll() {
        for item in items where item.mask.revealed {
            item.mask.revealed = false
            Self.redraw(item)
        }
    }

    public var hiddenCount: Int { Set(items.filter { !$0.mask.revealed }.compactMap { $0.mask.groupID }).count }
    public var revealedCount: Int { Set(items.filter { $0.mask.revealed }.compactMap { $0.mask.groupID }).count }

    /// 속성만 바뀐 가림막은 다시 붙여야 화면이 갱신된다
    private static func redraw(_ item: Item) {
        item.page.removeAnnotation(item.mask)
        item.page.addAnnotation(item.mask)
    }
}

// MARK: - 카드 모양

public enum PDFCards {
    public typealias Placed = PDFHighlights.Placed

    public static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// 가리개 표시 (주황 테두리)
    public static func occlusionBox(_ r: CGRect) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: r, forType: .square, withProperties: nil)
        let tint = PlatformColor(ThemeColors.occlusion)
        a.color = tint
        a.interiorColor = tint.withAlphaComponent(0.12)
        let border = PDFBorder()
        border.lineWidth = 1.2
        a.border = border
        return a
    }

    /// 그림 가리개 카드: 표시 주석과 카드 (아직 페이지에 붙이지 않는다). 너무 작으면 nil.
    public static func occlusion(_ r: CGRect, docID: UUID, page: Int, id: UUID = UUID()) -> (annotation: PDFAnnotation, card: Card)? {
        guard r.width > 6, r.height > 6 else { return nil }
        let ann = occlusionBox(r)
        ann.userName = EngramTag(kind: .occlusion, mark: nil, id: id).string
        let card = Card(id: id, docID: docID, page: page, kind: .occlusion, mark: nil, prompt: "", answer: "", rect: r)
        return (ann, card)
    }

    /// 문제 영역 표시: 청록색 점선 테두리 (풀이 영역을 잡을 때는 초록)
    public static func problemBox(_ r: CGRect, solution: Bool = false) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: r, forType: .square, withProperties: nil)
        let tint = solution ? PlatformColor.systemGreen : PlatformColor.systemTeal
        a.color = tint
        a.interiorColor = tint.withAlphaComponent(0.06)
        let border = PDFBorder()
        border.lineWidth = 1.4
        border.style = .dashed
        border.dashPattern = [5, 3]
        a.border = border
        return a
    }

    /// 문제 카드: 표시 주석과 카드 (정답은 draft 에서)
    public static func problem(_ r: CGRect, draft: ProblemDraft, docID: UUID, page: Int,
                               id: UUID = UUID()) -> (annotation: PDFAnnotation, card: Card) {
        let ann = problemBox(r)
        ann.userName = EngramTag(kind: .problem, mark: nil, id: id).string
        let spec = draft.spec(keeping: nil)
        let card = Card(id: id, docID: docID, page: page, kind: .occlusion, mark: nil,
                        prompt: draft.trimmedTopic, answer: draft.answerText(spec), rect: r, problem: spec)
        return (ann, card)
    }

    // MARK: 질문

    /// 질문 칩 크기 (맥은 칩을 그리고, iPad 는 PDFKit 메모 아이콘으로 보인다)
    public static let chipHeight: CGFloat = 18
    public static let chipFont = PlatformFont.systemFont(ofSize: 8.5, weight: .medium)
    public static let questionTint = PlatformColor(RGBA(0.47, 0.30, 0.86))
    public static let noteTint = PlatformColor(RGBA(0.90, 0.60, 0.05))

    public static func chipSize(for question: String) -> CGSize {
        let w = (question as NSString).size(withAttributes: [.font: chipFont]).width
        return CGSize(width: min(max(w + chipHeight + 14, 60), 220), height: chipHeight)
    }

    /// 메모 주석 내용: 답이 있으면 "Q. 질문\nA. 답"
    public static func noteContents(_ q: String, _ a: String) -> String {
        a.isEmpty ? q : "Q. \(q)\nA. \(a)"
    }

    public static func parseNote(_ contents: String?) -> (question: String, answer: String) {
        let s = contents ?? ""
        if s.hasPrefix("Q. "), let r = s.range(of: "\nA. ") {
            return (String(s[s.index(s.startIndex, offsetBy: 3)..<r.lowerBound]), String(s[r.upperBound...]))
        }
        return (s, "")
    }

    /// 페이지 밖으로 나가지 않게
    public static func clamp(_ r: CGRect, to page: PDFPage) -> CGRect {
        let box = page.bounds(for: .mediaBox)
        var o = r.origin
        o.x = min(max(o.x, box.minX + 2), box.maxX - r.width - 2)
        o.y = min(max(o.y, box.minY + 2), box.maxY - r.height - 2)
        return CGRect(origin: o, size: r.size)
    }

    /// 칩 크기에 맞춘 사각형 — 누른 점이 배지 중앙에 오도록
    public static func chipRect(question: String, anchor p: CGPoint, on page: PDFPage) -> CGRect {
        let size = chipSize(for: question)
        let r = CGRect(x: p.x - chipHeight / 2, y: p.y - chipHeight / 2, width: size.width, height: size.height)
        return clamp(r, to: page)
    }

    /// 질문 메모 주석의 모양 (답이 있으면 카드 색과 물음표)
    public static func style(question ann: PDFAnnotation, question q: String, answer a: String) {
        ann.contents = noteContents(q, a)
        ann.color = a.isEmpty ? noteTint : questionTint
        ann.iconType = a.isEmpty ? .note : .help
    }

    /// 질문 메모와 (답이 있으면) 질문 카드
    public static func question(_ q: String, answer a: String, at anchor: CGPoint, on page: PDFPage, pageIndex: Int,
                                docID: UUID, shape: QuestionShape = .plain,
                                id: UUID = UUID()) -> (annotation: PDFAnnotation, card: Card?) {
        let r = chipRect(question: q, anchor: anchor, on: page)
        let ann = PDFAnnotation(bounds: r, forType: .text, withProperties: nil)
        style(question: ann, question: q, answer: a)
        ann.userName = EngramTag(kind: .question, mark: nil, id: id).string
        guard !a.isEmpty else { return (ann, nil) }
        var card = Card(id: id, docID: docID, page: pageIndex, kind: .question, mark: nil, prompt: q, answer: a, rect: r)
        shape.apply(to: &card)
        return (ann, card)
    }

    // MARK: 빈칸

    /// 칠한 곳으로 빈칸 카드. 문장을 못 찾거나 마침표로 끝나지 않는 글(표, "키워드: 설명")이면
    /// 같은 줄 양옆 글자를 단서로 삼는다 (cued).
    public static func cloze(for sel: PDFSelection, on page: PDFPage, rect: CGRect, mark: Mark, docID: UUID,
                             pageIndex: Int, id: UUID) -> (card: Card, cued: Bool)? {
        guard let raw = sel.string else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let answer = TextContext.normalize(text)
        let sentence = PDFHighlights.sentence(for: sel, on: page, answer: answer)
        let bounded = sentence.map { s in s.last.map { ".!?。！？".contains($0) } ?? false } ?? false
        var context = sentence ?? ""
        var cued = false
        if !bounded, let row = rowContext(for: answer, rect: rect, on: page) {
            context = row
            cued = true
        }
        let card = Card(id: id, docID: docID, page: pageIndex, kind: .cloze, mark: mark,
                        prompt: context, answer: answer, rect: rect)
        return (card, cued)
    }

    /// 칠한 곳과 같은 줄(여러 줄이면 그 높이 전체)에서 왼쪽·오른쪽에 있는 글자를 단서로 붙인 문맥.
    /// 표의 한 행이나 "키워드: 설명" 줄에서 설명만 칠했을 때 키워드가 앞면에 남는다.
    public static func rowContext(for answer: String, rect: CGRect, on page: PDFPage) -> String? {
        guard !rect.isNull, rect.height > 1 else { return nil }
        let box = page.bounds(for: .mediaBox)
        let band = rect.insetBy(dx: 0, dy: min(1, rect.height * 0.1))
        func text(_ r: CGRect) -> String {
            guard r.width > 2 else { return "" }
            return TextContext.normalize(page.selection(for: r)?.string ?? "")
        }
        var left = text(CGRect(x: box.minX, y: band.minY, width: rect.minX - 2 - box.minX, height: band.height))
        var right = text(CGRect(x: rect.maxX + 2, y: band.minY, width: box.maxX - rect.maxX - 2, height: band.height))
        if left.count > 160 { left = "…" + String(left.suffix(160)) }
        if right.count > 160 { right = String(right.prefix(160)) + "…" }
        guard left.count + right.count >= 2 else { return nil }
        return [left, answer, right].filter { !$0.isEmpty }.joined(separator: "   ")
    }

    // MARK: 후보로 만들기

    /// 후보 낱말이 PDF 어디에 있는지. 찾은 페이지를 먼저 보고, 페이지가 밀렸으면 문서 전체에서 같은 문장을 찾는다.
    public static func locate(_ s: CardSuggestion, in document: PDFDocument) -> PDFSelection? {
        func find(on index: Int, anywhere: Bool) -> PDFSelection? {
            guard let page = document.page(at: index), let text = page.string, !text.isEmpty,
                  let r = TermSuggester.locate(term: s.term, sentence: s.sentence, in: text, anywhere: anywhere)
            else { return nil }
            return page.selection(for: r)
        }
        if s.page < document.pageCount, let sel = find(on: s.page, anywhere: false) { return sel }
        for i in 0..<document.pageCount where i != s.page {
            if let sel = find(on: i, anywhere: false) { return sel }
        }
        return s.page < document.pageCount ? find(on: s.page, anywhere: true) : nil
    }

    /// 고른 규칙 후보를 직접 칠한 것과 똑같이: 형광펜 주석과 빈칸 카드 (아직 붙이지 않는다)
    public static func suggested(_ picks: [CardSuggestion], in document: PDFDocument,
                                 docID: UUID) -> (items: [Placed], cards: [Card]) {
        var items: [Placed] = []
        var cards: [Card] = []
        for s in picks {
            guard let sel = locate(s, in: document) else { continue }
            let gid = UUID()
            let made = PDFHighlights.annotations(for: sel, mark: s.mark, id: gid)
            guard let page = made.page, !made.items.isEmpty else { continue }
            items += made.items
            cards.append(Card(id: gid, docID: docID, page: document.index(for: page), kind: .cloze, mark: s.mark,
                              prompt: s.sentence, answer: s.term, rect: made.rect))
        }
        return (items, cards)
    }

    /// 고른 AI 후보: 빈칸은 형광펜과 빈칸 카드, 응용 질문은 근거 문장 옆 질문 메모와 질문 카드
    public static func assistant(_ picks: [AssistantCandidate], in document: PDFDocument,
                                 docID: UUID) -> (items: [Placed], cards: [Card]) {
        var items: [Placed] = []
        var cards: [Card] = []
        for c in picks {
            switch c.kind {
            case .cloze:
                guard let s = c.suggestion else { continue }
                let made = suggested([s], in: document, docID: docID)
                items += made.items
                cards += made.cards
            case .question:
                guard let page = document.page(at: c.page) else { continue }
                // 근거 문장 오른쪽 위에 붙인다 (못 찾으면 쪽 위 여백)
                let box = page.bounds(for: .mediaBox)
                var anchor = CGPoint(x: box.maxX - 40, y: box.maxY - 40)
                if let text = page.string,
                   let r = TermSuggester.locate(term: c.quote, sentence: c.quote, in: text, anywhere: true),
                   let bounds = page.selection(for: r)?.bounds(for: page), !bounds.isNull {
                    anchor = CGPoint(x: bounds.maxX + 6, y: bounds.maxY)
                }
                let made = question(c.question, answer: c.answer, at: anchor, on: page, pageIndex: c.page, docID: docID)
                items.append((made.annotation, page))
                if let card = made.card { cards.append(card) }
            }
        }
        return (items, cards)
    }
}

// MARK: - 만드는 중

/// 질문을 적는 중 (누른 곳, 고치는 중이면 그 ID와 예전 값)
public struct PendingQuestion: Identifiable {
    public let id = UUID()
    public let pageIndex: Int
    public let point: CGPoint
    /// 기존 질문을 고치는 중이면 그 ID
    public var editingID: UUID?
    public var question: String
    public var answer: String
    /// 서술형 카드의 채점 기준, 순서 카드의 단계 (고칠 때)
    public var rubric: [String]?
    public var steps: [String]?

    public init(pageIndex: Int, point: CGPoint, editingID: UUID? = nil, question: String = "", answer: String = "",
                rubric: [String]? = nil, steps: [String]? = nil) {
        self.pageIndex = pageIndex
        self.point = point
        self.editingID = editingID
        self.question = question
        self.answer = answer
        self.rubric = rubric
        self.steps = steps
    }
}

/// 문제 영역을 잡고 정답을 적는 중
public struct PendingProblem: Identifiable {
    public let id = UUID()
    public let pageIndex: Int
    public let rect: CGRect

    public init(pageIndex: Int, rect: CGRect) {
        self.pageIndex = pageIndex
        self.rect = rect
    }
}

// MARK: - 쪽 글자

/// 카드 후보·AI 도우미에 넘길 쪽 글자와 굵은 글씨
public enum PageTextExtractor {
    /// 파일을 따로 열어 읽는다. 화면의 문서와 페이지 수가 다르면 nil (저장 전이면 어긋난다).
    public static func pages(url: URL, expectedPages: Int, skip: Set<Int>) -> [TermSuggester.PageText]? {
        guard let doc = PDFDocument(url: url), doc.pageCount == expectedPages else { return nil }
        return pages(doc, skip: skip)
    }

    /// 한 번에 읽는 쪽 수 (그보다 길면 앞쪽만).
    /// 굵은 글씨를 보려고 읽는 attributedString 이 쪽마다 5~10ms 라서 800쪽이면 몇 초 걸린다 (뒤에서 읽는다).
    /// PDFKit 이 글자 읽기를 한 줄로 처리해서, 문서를 여러 개 열어 동시에 읽어도 빨라지지 않았다 (v1.0 성능 기준에서 재 봄).
    public static let maxPages = 800

    /// 쪽마다 글자와 굵은 글씨 (skip 쪽은 뺀다, 800쪽까지)
    public static func pages(_ doc: PDFDocument, skip: Set<Int> = []) -> [TermSuggester.PageText] {
        var pages: [TermSuggester.PageText] = []
        for i in 0..<min(doc.pageCount, maxPages) where !skip.contains(i) {
            guard let page = doc.page(at: i), let attr = page.attributedString, attr.length > 0 else { continue }
            pages.append(TermSuggester.PageText(page: i, text: attr.string, emphasized: boldRuns(attr)))
        }
        return pages
    }

    /// 굵은 글씨로 쓴 짧은 말. 줄 전체가 굵으면 제목이라 뺀다.
    public static func boldRuns(_ s: NSAttributedString) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        let ns = s.string as NSString
        s.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { value, range, _ in
            guard let font = value as? PlatformFont, isBold(font) else { return }
            let run = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            let line = ns.substring(with: ns.lineRange(for: range)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...40).contains(run.count), run.count < line.count, seen.insert(run).inserted else { return }
            out.append(run)
        }
        return out
    }

    static func isBold(_ font: PlatformFont) -> Bool {
        #if os(macOS)
        if font.fontDescriptor.symbolicTraits.contains(.bold) { return true }
        #else
        if font.fontDescriptor.symbolicTraits.contains(.traitBold) { return true }
        #endif
        // PDF 에 묻힌 글꼴은 특성이 비어 있는 일이 많아 이름으로도 본다 (예: ABCDEF+NanumGothicBold)
        let name = font.fontName.lowercased()
        return ["bold", "black", "heavy", "semibold", "demibold"].contains { name.contains($0) }
    }
}

// MARK: - 떠올리기 기록

/// 가리기 모드에서 떠올린 한 번 (되돌리기용)
public struct RecallRecord {
    public let event: ReviewEvent?
    public let before: Card
    public let wasNew: Bool
    public let scheduled: Bool
    /// 일정이 바뀐 카드 (연습 문서면 before 와 같다)
    public let after: Card
}

/// 덮고 쓴 다음 칠한 것과 비교하기
public struct RecallCheck: Identifiable {
    public let id = UUID()
    public let page: Int
    public let summary: String
    public let cards: [Card]

    public init(page: Int, summary: String, cards: [Card]) {
        self.page = page
        self.summary = summary
        self.cards = cards
    }
}

extension Store {
    /// 가리기 모드에서 떠올렸는지 — 복습 한 번으로 친다 (일정·기록에 들어감). 연습 문서는 일정을 두고 몰아보기로 적는다.
    public func recordRecall(cardID: UUID, rating: Rating, seconds: Double, at now: Date = Date()) -> RecallRecord? {
        guard let before = card(id: cardID) else { return nil }
        var card = before
        let wasNew = card.srs.phase == .new
        let schedule = !isPractice(before.docID)
        if schedule {
            card.srs = Scheduler.next(card, rating, now: now, in: self)
            updateCard(card)
            if wasNew { logNewIntroduced(docID: before.docID, at: now) }
        }
        let event = logReview(before, rating: rating, seconds: seconds, kind: schedule ? .cover : .cram, at: now)
        return RecallRecord(event: event, before: before, wasNew: wasNew, scheduled: schedule, after: card)
    }

    public func undoRecall(_ record: RecallRecord) {
        undoReview(record.event, restoring: record.before, newIntroduced: record.wasNew && record.scheduled)
    }

    /// 덮고 쓴 쪽에서 비교할 카드 (가리개는 글로 쓸 수 없어서 뺀다)
    public func recallCheck(docID: UUID, page: Int) -> RecallCheck? {
        let summary = document(docID)?.pageSummaries[page] ?? ""
        let cards = cards(docID: docID).filter { $0.page == page && $0.kind != .occlusion && !$0.isSuspended }
        guard !cards.isEmpty else { return nil }
        return RecallCheck(page: page, summary: summary, cards: cards)
    }

    /// 비교한 결과를 공부 기록에 남긴다 (복습 일정은 그대로). 놓친 카드를 돌려준다.
    public func finishRecallCheck(_ check: RecallCheck, remembered: Set<UUID>, at now: Date = Date()) -> [UUID] {
        for card in check.cards {
            logReview(card, rating: remembered.contains(card.id) ? .good : .again, seconds: 0, kind: .coverWrite, at: now)
        }
        return check.cards.map(\.id).filter { !remembered.contains($0) }
    }
}

// MARK: - 카드 후보 찾기

/// 규칙·AI 로 카드 후보를 찾는다 (맥 리더와 iPad 리더가 같이 쓴다)
public enum CandidateFinder {
    public struct Failure: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// 규칙으로 용어·정의 후보 (파일을 따로 열어 읽는다)
    public static func rules(url: URL, expectedPages: Int, skip: Set<Int>,
                             existing: Set<String>) async -> [CardSuggestion]? {
        await Task.detached(priority: .utility) {
            guard let pages = PageTextExtractor.pages(url: url, expectedPages: expectedPages, skip: skip) else { return nil }
            return TermSuggester.suggest(pages: pages, existingAnswers: existing)
        }.value
    }

    /// AI 도우미로 후보. 규칙으로 돌아왔으면 규칙 탭에 이미 있는 낱말은 뺀다. (후보, 화면에 보일 한 줄)
    public static func assistant(url: URL, expectedPages: Int, skip: Set<Int>, existing: Set<String>,
                                 ruleTerms: Set<String>, using assistant: StudyAssistant, model: AssistantModel,
                                 progress: @escaping @Sendable (Double) -> Void) async throws -> ([AssistantCandidate], String) {
        let pages = await Task.detached(priority: .utility) {
            PageTextExtractor.pages(url: url, expectedPages: expectedPages, skip: skip)
        }.value
        guard let pages else { throw Failure(message: "문서를 다시 읽지 못했어요. 저장한 뒤 다시 해 주세요.") }
        guard !pages.isEmpty else { throw Failure(message: "글자가 있는 쪽이 없어요.") }
        let run = try await AssistantRouter.suggest(using: assistant, pages: pages, existing: existing, progress: progress)
        var found = run.value
        if run.source == .rules { found.removeAll { ruleTerms.contains($0.term) } }
        return (found, note(run, model: model))
    }

    /// Claude 로 보내기 전에 보여 줄 비용 어림. 앞쪽 몇 쪽의 글자 수로 문서 전체를 어림한다.
    public static func estimate(_ document: PDFDocument, skip: Set<Int>, model: AssistantModel) -> AssistantCost.Estimate? {
        let indices = (0..<document.pageCount).filter { !skip.contains($0) }
        guard !indices.isEmpty else { return nil }
        let sample = indices.prefix(12).compactMap { document.page(at: $0)?.string }
        guard !sample.isEmpty else { return nil }
        let pages = indices.enumerated().map { i, page in
            TermSuggester.PageText(page: page, text: sample[i % sample.count])
        }
        return AssistantCost.estimate(pages, model: model)
    }

    public static func note(_ run: AssistantRun<[AssistantCandidate]>, model: AssistantModel) -> String {
        var parts: [String] = []
        if let reason = run.fallback {
            parts.append("\(reason.errorDescription ?? "AI를 쓸 수 없어요.") 그래서 규칙으로 찾았어요.")
        } else {
            parts.append("\(run.source.label)\(run.source == .claude ? " \(model.label)" : "")로 찾았어요.")
        }
        if run.skipped > 0 { parts.append("\(run.skipped)묶음은 모델이 답하지 않아 건너뛰었어요.") }
        if let usage = run.usage, run.source == .claude {
            parts.append("쓴 비용 약 \(AssistantCost.label(usage.dollars(model))) (입력 \(usage.inputTokens)·출력 \(usage.outputTokens)토큰).")
        }
        return parts.joined(separator: " ")
    }
}
