import AppKit
import PDFKit

/// 목차에 넣을 제목과 그 위치(글자 번호)
struct OutlineMark {
    var title: String
    var level: Int
    var location: Int
}

/// 한 덩어리의 글. 여러 장(chapter)을 넘기면 장마다 새 페이지에서 시작한다.
struct RichChapter {
    var text: NSAttributedString
    var marks: [OutlineMark] = []
}

/// 다크 모드여도 글자가 흰색으로 찍히지 않게, 밝은 화면 기준으로 실행한다.
func inLightAppearance(_ body: @escaping () -> Void) {
    if let aqua = NSAppearance(named: .aqua) {
        aqua.performAsCurrentDrawingAppearance(body)
    } else {
        body()
    }
}

/// 서식 있는 글을 A4 PDF 로 찍는다. 글자는 진짜 텍스트로 들어가서 칠하기·검색이 된다.
enum TextPaginator {
    static let pageSize = CGSize(width: 595, height: 842)
    static let margin = NSEdgeInsets(top: 62, left: 62, bottom: 66, right: 62)

    struct Entry {
        var title: String
        var level: Int
        var page: Int
        var y: CGFloat
    }

    static func document(_ chapters: [RichChapter]) -> PDFDocument? {
        var data: Data?
        var entries: [Entry] = []
        inLightAppearance {
            if let rendered = TextPaginator.render(chapters) {
                data = rendered.data
                entries = rendered.entries
            }
        }
        guard let data, let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        addOutline(entries, to: doc)
        return doc
    }

    static func plainChapter(_ text: String, code: Bool) -> RichChapter {
        var t = text.replacingOccurrences(of: "\r\n", with: "\n")
        if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        if code { t = t.replacingOccurrences(of: "\t", with: "    ") }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = code ? 1.5 : 4
        style.paragraphSpacing = code ? 0 : 6
        if code { style.lineBreakMode = .byCharWrapping }
        let font = code ? NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular) : NSFont.systemFont(ofSize: 12)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(white: 0.1, alpha: 1),
            .paragraphStyle: style,
        ]
        return RichChapter(text: NSAttributedString(string: t, attributes: attrs))
    }

    // MARK: 찍기

    private static func render(_ chapters: [RichChapter]) -> (data: Data, entries: [Entry])? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }

        let content = CGRect(x: margin.left, y: margin.top,
                             width: pageSize.width - margin.left - margin.right,
                             height: pageSize.height - margin.top - margin.bottom)
        var pageNo = 0
        var entries: [Entry] = []

        for chapter in chapters where chapter.text.length > 0 {
            let storage = NSTextStorage(attributedString: prepared(chapter.text, fit: content.size))
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)

            // 글이 다 들어갈 때까지 페이지(텍스트 컨테이너)를 늘린다
            var containers: [NSTextContainer] = []
            while containers.count < 5000 {
                let container = NSTextContainer(size: content.size)
                container.lineFragmentPadding = 0
                layout.addTextContainer(container)
                containers.append(container)
                let range = layout.glyphRange(for: container)
                if NSMaxRange(range) >= layout.numberOfGlyphs || range.length == 0 { break }
            }

            let firstPage = pageNo
            for mark in chapter.marks {
                var page = firstPage
                var y = pageSize.height - margin.top
                if storage.length > 0 {
                    let location = min(max(mark.location, 0), storage.length - 1)
                    let glyph = layout.glyphIndexForCharacter(at: location)
                    if glyph < layout.numberOfGlyphs,
                       let container = layout.textContainer(forGlyphAt: glyph, effectiveRange: nil),
                       let index = containers.firstIndex(where: { $0 === container }) {
                        page = firstPage + index
                        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                        y = pageSize.height - margin.top - line.minY + 6
                    }
                }
                entries.append(Entry(title: mark.title, level: mark.level, page: page, y: min(y, pageSize.height)))
            }

            for container in containers {
                let range = layout.glyphRange(for: container)
                ctx.beginPDFPage(nil)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(box)
                ctx.saveGState()
                ctx.translateBy(x: 0, y: pageSize.height)
                ctx.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                if range.length > 0 {
                    layout.drawBackground(forGlyphRange: range, at: content.origin)
                    layout.drawGlyphs(forGlyphRange: range, at: content.origin)
                }
                pageNo += 1
                let number = NSAttributedString(string: "\(pageNo)", attributes: [
                    .font: NSFont.systemFont(ofSize: 9),
                    .foregroundColor: NSColor(white: 0.55, alpha: 1),
                ])
                let size = number.size()
                number.draw(at: CGPoint(x: (pageSize.width - size.width) / 2,
                                        y: pageSize.height - margin.bottom / 2 - size.height / 2))
                NSGraphicsContext.restoreGraphicsState()
                ctx.restoreGState()
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        guard pageNo > 0 else { return nil }
        return (data as Data, entries)
    }

    /// 색이 빠진 글자는 검정으로, 너무 큰 그림은 페이지에 맞게 줄인다.
    private static func prepared(_ source: NSAttributedString, fit: CGSize) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: source)
        let all = NSRange(location: 0, length: m.length)
        m.enumerateAttribute(.foregroundColor, in: all, options: []) { value, range, _ in
            if value == nil { m.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
        }
        m.enumerateAttribute(.attachment, in: all, options: []) { value, range, _ in
            guard let attachment = value as? NSTextAttachment, let image = image(of: attachment) else { return }
            let size = image.size
            guard size.width > 0, size.height > 0 else { return }
            let scale = min(1, fit.width / size.width, fit.height * 0.9 / size.height)
            let sized = (image.copy() as? NSImage) ?? image
            sized.size = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let fresh = NSTextAttachment()
            fresh.attachmentCell = NSTextAttachmentCell(imageCell: sized)
            m.addAttribute(.attachment, value: fresh, range: range)
        }
        return m
    }

    private static func image(of attachment: NSTextAttachment) -> NSImage? {
        if let image = attachment.image { return image }
        if let cell = attachment.attachmentCell as? NSTextAttachmentCell, let image = cell.image { return image }
        if let data = attachment.fileWrapper?.regularFileContents, let image = NSImage(data: data) { return image }
        if let data = attachment.contents, let image = NSImage(data: data) { return image }
        return nil
    }

    // MARK: 목차

    private static func addOutline(_ entries: [Entry], to doc: PDFDocument) {
        guard !entries.isEmpty else { return }
        let root = PDFOutline()
        var stack: [(level: Int, node: PDFOutline)] = [(-1, root)]
        for entry in entries {
            guard let page = doc.page(at: min(entry.page, doc.pageCount - 1)) else { continue }
            let item = PDFOutline()
            item.label = entry.title
            item.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: entry.y))
            while let top = stack.last, top.level >= entry.level, stack.count > 1 { stack.removeLast() }
            guard let parent = stack.last?.node else { continue }
            parent.insertChild(item, at: parent.numberOfChildren)
            stack.append((entry.level, item))
        }
        doc.outlineRoot = root
    }
}
