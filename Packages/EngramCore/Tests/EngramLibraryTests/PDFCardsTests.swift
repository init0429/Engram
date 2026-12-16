import CoreText
import EngramCore
import Foundation
import PDFKit
import Testing
@testable import EngramLibrary

/// 글자가 든 한 쪽짜리 PDF (줄마다 굵게 쓸 낱말을 고를 수 있다)
func makeTextPDF(_ lines: [(text: String, bold: String?)]) -> PDFDocument {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let consumer = CGDataConsumer(data: data as CFMutableData)!
    let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    let regular = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, 14, nil)
    let bold = CTFontCreateWithName("AppleSDGothicNeo-Bold" as CFString, 14, nil)
    var y: CGFloat = 780
    for line in lines {
        let attr = NSMutableAttributedString(string: line.text, attributes: [.init(kCTFontAttributeName as String): regular])
        if let b = line.bold, let r = line.text.range(of: b) {
            attr.addAttribute(.init(kCTFontAttributeName as String), value: bold, range: NSRange(r, in: line.text))
        }
        let ct = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 50, y: y)
        CTLineDraw(ct, ctx)
        y -= 30
    }
    ctx.endPDFPage()
    ctx.closePDF()
    return PDFDocument(data: data as Data)!
}

@Suite("PDF 위 카드 만들기 (맥·iPad 공통)")
struct PDFCardsTests {
    let docID = UUID()

    func page(_ doc: PDFDocument) -> PDFPage { doc.page(at: 0)! }

    func bounds(of text: String, in doc: PDFDocument) -> CGRect {
        let p = page(doc)
        let r = (p.string! as NSString).range(of: text)
        return p.selection(for: r)!.bounds(for: p)
    }

    @Test("쪽 글자와 굵은 낱말을 읽고, 고른 후보는 칠한 것과 같은 형광펜·빈칸 카드가 된다")
    func suggestionsBecomeHighlights() throws {
        let doc = makeTextPDF([
            ("광합성은 빛 에너지를 화학 에너지로 바꾸는 과정이다.", "광합성"),
            ("세포 호흡은 포도당을 분해해 에너지를 얻는 과정이다.", nil),
        ])
        let pages = PageTextExtractor.pages(doc)
        #expect(pages.count == 1)
        #expect(pages[0].emphasized.contains("광합성"))

        let found = TermSuggester.suggest(pages: pages, existingAnswers: [])
        let pick = try #require(found.first { $0.term == "광합성" })
        let made = PDFCards.suggested([pick], in: doc, docID: docID)
        #expect(made.cards.count == 1)
        #expect(made.cards[0].answer == "광합성")
        #expect(made.cards[0].kind == .cloze)
        #expect(made.cards[0].prompt.contains("빛 에너지"))
        #expect(!made.items.isEmpty)
        #expect(made.items.allSatisfy { EngramTag($0.annotation.userName)?.id == made.cards[0].id })
    }

    @Test("마침표 없는 줄에서 설명만 칠하면 같은 줄 키워드를 단서로 붙인다")
    func rowContextCue() throws {
        let doc = makeTextPDF([("엽록체      광합성이 일어나는 세포 소기관", nil)])
        let p = page(doc)
        let target = "광합성이 일어나는 세포 소기관"
        let r = (p.string! as NSString).range(of: target)
        let sel = try #require(p.selection(for: r))
        let made = try #require(PDFCards.cloze(for: sel, on: p, rect: sel.bounds(for: p), mark: .key,
                                               docID: docID, pageIndex: 0, id: UUID()))
        #expect(made.cued)
        #expect(made.card.prompt.contains("엽록체"))
        #expect(made.card.answer == target)
    }

    @Test("가리개·문제·질문: 너무 작은 영역은 버리고, 질문은 답이 있을 때만 카드가 된다")
    func shapes() {
        let doc = makeTextPDF([("가리개 시험", nil)])
        let p = page(doc)
        #expect(PDFCards.occlusion(CGRect(x: 0, y: 0, width: 4, height: 30), docID: docID, page: 0) == nil)
        let occ = PDFCards.occlusion(CGRect(x: 10, y: 10, width: 80, height: 30), docID: docID, page: 0)
        #expect(occ?.card.kind == .occlusion)
        #expect(EngramTag(occ?.annotation.userName)?.kind == .occlusion)

        var draft = ProblemDraft()
        draft.kind = .choice
        draft.options = 4
        draft.choices = [2, 7]
        let problem = PDFCards.problem(CGRect(x: 10, y: 100, width: 200, height: 120), draft: draft, docID: docID, page: 0)
        #expect(problem.card.problem?.choices == [2])
        #expect(EngramTag(problem.annotation.userName)?.kind == .problem)

        let note = PDFCards.question("왜 초록색일까?", answer: "", at: CGPoint(x: 590, y: 840), on: p, pageIndex: 0, docID: docID)
        #expect(note.card == nil)
        #expect(p.bounds(for: .mediaBox).contains(note.annotation.bounds))   // 쪽 밖으로 나가지 않는다
        let essay = PDFCards.question("광합성의 의미", answer: "빛으로 양분을 만든다", at: CGPoint(x: 100, y: 400), on: p,
                                      pageIndex: 0, docID: docID, shape: .essay(rubric: ["빛", "양분"]))
        #expect(essay.card?.rubric == ["빛", "양분"])
        let parsed = PDFCards.parseNote(essay.annotation.contents)
        #expect(parsed.question == "광합성의 의미")
        #expect(parsed.answer == "빛으로 양분을 만든다")
    }

    @Test("가리기: 칠한 곳·가리개만 덮고, 누르면 그 묶음을 뒤집고, 모두 다시 가린다")
    func recallMasks() {
        let doc = makeTextPDF([("광합성은 빛 에너지를 화학 에너지로 바꾸는 과정이다.", nil)])
        let p = page(doc)
        let sel = p.selection(for: (p.string! as NSString).range(of: "광합성"))!
        let hl = PDFHighlights.annotations(for: sel, mark: .key, id: UUID())
        for item in hl.items { p.addAnnotation(item.annotation) }
        let occ = PDFCards.occlusion(CGRect(x: 300, y: 300, width: 80, height: 40), docID: docID, page: 0)!
        p.addAnnotation(occ.annotation)
        let q = PDFCards.question("질문", answer: "답", at: CGPoint(x: 100, y: 100), on: p, pageIndex: 0, docID: docID)
        p.addAnnotation(q.annotation)

        let masks = RecallMasks()
        masks.cover(doc)
        #expect(masks.hiddenCount == 2)
        #expect(p.annotations.filter { $0 is MaskAnnotation }.count == masks.items.count)

        let hit = masks.toggle(at: CGPoint(x: hl.rect.midX, y: hl.rect.midY), on: p)
        #expect(hit?.revealed == true)
        #expect(masks.revealedCount == 1)
        #expect(masks.toggle(at: CGPoint(x: 100, y: 100), on: p) == nil)   // 질문 표시는 덮지 않는다
        masks.hideAll()
        #expect(masks.revealedCount == 0)
        masks.removeAll()
        #expect(!p.annotations.contains { $0 is MaskAnnotation })
    }

    @Test("가리기에서 떠올린 것은 복습 한 번으로 들어가고 되돌릴 수 있다")
    func recordRecall() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        store.addImported(id: docID, title: "생물", pdfURL: dir.appendingPathComponent("x.pdf"), pageCount: 1,
                          source: SourceInfo(kind: "pdf", files: [], importedAt: Date()))
        let card = Card(id: UUID(), docID: docID, page: 0, kind: .cloze, prompt: "광합성이란 무엇인가.", answer: "광합성")
        store.addCard(card)
        let record = try #require(store.recordRecall(cardID: card.id, rating: .good, seconds: 3))
        #expect(record.scheduled)
        #expect(store.card(id: card.id)?.srs.reps == 1)
        #expect(store.reviewLog.last?.effectiveKind == .cover)
        store.undoRecall(record)
        #expect(store.card(id: card.id)?.srs.reps == 0)
        #expect(store.reviewLog.isEmpty)

        // 덮고 쓴 뒤 비교: 기록만 남고 일정은 그대로
        let check = try #require(store.recallCheck(docID: docID, page: 0))
        let missed = store.finishRecallCheck(check, remembered: [])
        #expect(missed == [card.id])
        #expect(store.reviewLog.last?.effectiveKind == .coverWrite)
        #expect(store.card(id: card.id)?.srs.reps == 0)
    }
}
