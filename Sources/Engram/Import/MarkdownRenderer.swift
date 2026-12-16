import AppKit

/// 마크다운을 서식 있는 글로 바꾼다. 제목은 PDF 목차가 된다.
/// 지원: 제목, 문단, 목록(체크박스 포함), 인용, 코드 블록, 표, 구분선, 그림, 굵게·기울임·코드·링크·취소선
enum MarkdownRenderer {
    static let ink = NSColor(white: 0.1, alpha: 1)
    static let muted = NSColor(white: 0.38, alpha: 1)
    static let linkColor = NSColor(srgbRed: 0.1, green: 0.38, blue: 0.82, alpha: 1)
    static let bodySize: CGFloat = 12

    static func render(_ source: String, base: URL?) -> RichChapter {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if let first = lines.first, first.hasPrefix("\u{FEFF}") { lines[0] = String(first.dropFirst()) }

        // 맨 앞 YAML 머리말(--- ... ---)은 건너뛴다
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }

        let b = MarkdownBuilder(base: base)
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)

            if t.hasPrefix("```") || t.hasPrefix("~~~") || t == "$$" {
                b.flush()
                let fence = t == "$$" ? "$$" : String(t.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                b.code(code)
                continue
            }
            if t.isEmpty {
                b.flush()
                i += 1
                continue
            }
            if !b.paragraph.isEmpty, let level = setextLevel(t) {
                let text = b.paragraph.joined(separator: " ")
                b.paragraph = []
                b.heading(level, text)
                i += 1
                continue
            }
            if let h = heading(t) {
                b.flush()
                b.heading(h.level, h.text)
                i += 1
                continue
            }
            if isRule(t) {
                b.flush()
                b.rule()
                i += 1
                continue
            }
            if t.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                b.flush()
                var rows = [cells(t)]
                i += 2
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    rows.append(cells(row))
                    i += 1
                }
                b.table(rows)
                continue
            }
            if t.hasPrefix(">") {
                b.flush()
                var quote: [String] = []
                while i < lines.count {
                    let q = lines[i].trimmingCharacters(in: .whitespaces)
                    guard q.hasPrefix(">") else { break }
                    quote.append(String(q.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                b.quote(quote)
                continue
            }
            if let item = listItem(line) {
                b.flush()
                b.list(item)
                i += 1
                continue
            }
            if let image = imageLine(t) {
                b.flush()
                b.image(alt: image.alt, src: image.src)
                i += 1
                continue
            }
            b.paragraph.append(t)
            i += 1
        }
        b.flush()
        return RichChapter(text: b.out, marks: b.marks)
    }

    // MARK: 줄 단위 판별

    static func heading(_ t: String) -> (level: Int, text: String)? {
        let hashes = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = t.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return (hashes, text.trimmingCharacters(in: .whitespaces))
    }

    static func setextLevel(_ t: String) -> Int? {
        guard t.count >= 2 else { return nil }
        if t.allSatisfy({ $0 == "=" }) { return 1 }
        if t.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    static func isRule(_ t: String) -> Bool {
        let s = t.replacingOccurrences(of: " ", with: "")
        guard s.count >= 3, let c = s.first, "-*_".contains(c) else { return false }
        return s.allSatisfy { $0 == c }
    }

    static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func isTableSeparator(_ line: String) -> Bool {
        let parts = cells(line)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            let s = part.replacingOccurrences(of: ":", with: "")
            return !s.isEmpty && s.allSatisfy { $0 == "-" }
        }
    }

    struct ListItem {
        var level: Int
        var marker: String
        var text: String
    }

    static func listItem(_ line: String) -> ListItem? {
        let indent = line.prefix(while: { $0 == " " }).count
        let rest = line.dropFirst(indent)
        let level = indent / 2

        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            var text = String(rest.dropFirst(2))
            var marker = "•"
            if text.hasPrefix("[ ] ") {
                marker = "☐"
                text.removeFirst(4)
            } else if text.lowercased().hasPrefix("[x] ") {
                marker = "☑"
                text.removeFirst(4)
            }
            return ListItem(level: level, marker: marker, text: text)
        }

        let digits = rest.prefix(while: { $0.isNumber })
        if !digits.isEmpty, digits.count <= 4 {
            let after = rest.dropFirst(digits.count)
            if let dot = after.first, dot == "." || dot == ")", after.dropFirst().first == " " {
                return ListItem(level: level, marker: "\(digits).", text: String(after.dropFirst(2)))
            }
        }
        return nil
    }

    private static let imagePattern = try? NSRegularExpression(
        pattern: #"^!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)$"#)

    static func imageLine(_ t: String) -> (alt: String, src: String)? {
        guard let re = imagePattern,
              let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let alt = Range(m.range(at: 1), in: t),
              let src = Range(m.range(at: 2), in: t) else { return nil }
        return (String(t[alt]), String(t[src]))
    }

    // MARK: 줄 안 서식

    static func inline(_ source: String, font: NSFont, color: NSColor = ink) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return NSAttributedString(string: source, attributes: base)
        }
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            var attrs = base
            var f = font
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    f = NSFont.monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: .regular)
                    attrs[.backgroundColor] = NSColor(white: 0.92, alpha: 1)
                }
                if intent.contains(.stronglyEmphasized) {
                    f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask)
                }
                if intent.contains(.emphasized) {
                    f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask)
                }
                if intent.contains(.strikethrough) {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            if let link = run.link {
                attrs[.foregroundColor] = linkColor
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.link] = link
            }
            attrs[.font] = f
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        return out
    }

    /// 서식 기호를 뺀 글자만 (목차 제목용)
    static func plain(_ source: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: source, options: options) else { return source }
        return String(parsed.characters)
    }
}

// MARK: - 블록 쌓기

private final class MarkdownBuilder {
    let out = NSMutableAttributedString()
    var marks: [OutlineMark] = []
    var paragraph: [String] = []
    let base: URL?

    init(base: URL?) {
        self.base = base
    }

    private var body: NSFont { NSFont.systemFont(ofSize: MarkdownRenderer.bodySize) }

    static func style(after: CGFloat = 8, before: CGFloat = 0, line: CGFloat = 3) -> NSMutableParagraphStyle {
        let s = NSMutableParagraphStyle()
        s.lineSpacing = line
        s.paragraphSpacing = after
        s.paragraphSpacingBefore = before
        return s
    }

    private func append(_ content: NSAttributedString, style: NSParagraphStyle) {
        let m = NSMutableAttributedString(attributedString: content)
        var endFont = body
        if m.length > 0, let f = m.attribute(.font, at: m.length - 1, effectiveRange: nil) as? NSFont { endFont = f }
        m.append(NSAttributedString(string: "\n", attributes: [.font: endFont]))
        m.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: m.length))
        out.append(m)
    }

    func flush() {
        guard !paragraph.isEmpty else { return }
        let text = paragraph.joined(separator: " ")
        paragraph = []
        append(MarkdownRenderer.inline(text, font: body), style: Self.style())
    }

    func heading(_ level: Int, _ text: String) {
        let sizes: [CGFloat] = [22, 18, 15, 13, 12, 12]
        let clamped = min(max(level, 1), 6)
        let font = NSFont.systemFont(ofSize: sizes[clamped - 1], weight: clamped <= 2 ? .bold : .semibold)
        if clamped <= 3 {
            marks.append(OutlineMark(title: MarkdownRenderer.plain(text), level: clamped - 1, location: out.length))
        }
        append(MarkdownRenderer.inline(text, font: font), style: Self.style(after: 6, before: clamped <= 2 ? 16 : 10, line: 2))
    }

    func list(_ item: MarkdownRenderer.ListItem) {
        let indent: CGFloat = 18
        let s = Self.style(after: 3)
        s.firstLineHeadIndent = indent * CGFloat(item.level)
        s.headIndent = indent * CGFloat(item.level + 1)
        s.tabStops = [NSTextTab(textAlignment: .left, location: s.headIndent)]
        s.defaultTabInterval = indent
        let m = NSMutableAttributedString(string: item.marker + "\t", attributes: [
            .font: body, .foregroundColor: MarkdownRenderer.ink,
        ])
        m.append(MarkdownRenderer.inline(item.text, font: body))
        append(m, style: s)
    }

    func quote(_ lines: [String]) {
        let block = NSTextBlock()
        block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
        block.setBorderColor(NSColor(white: 0.78, alpha: 1), for: .minX)
        block.setWidth(10, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)

        var paragraphs: [String] = []
        var current: [String] = []
        for line in lines {
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current.joined(separator: " ")) }
                current = []
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paragraphs.append(current.joined(separator: " ")) }

        for (n, p) in paragraphs.enumerated() {
            let s = Self.style(after: n == paragraphs.count - 1 ? 0 : 4)
            s.textBlocks = [block]
            append(MarkdownRenderer.inline(p, font: body, color: MarkdownRenderer.muted), style: s)
        }
    }

    func code(_ lines: [String]) {
        let block = NSTextBlock()
        block.backgroundColor = NSColor(white: 0.955, alpha: 1)
        block.setWidth(8, type: .absoluteValueType, for: .padding)
        block.setWidth(8, type: .absoluteValueType, for: .margin, edge: .maxY)
        let s = Self.style(after: 0, line: 1.5)
        s.textBlocks = [block]
        s.lineBreakMode = .byCharWrapping
        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let text = (lines.isEmpty ? [" "] : lines)
            .map { $0.replacingOccurrences(of: "\t", with: "    ") }
            .joined(separator: "\n")
        append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: MarkdownRenderer.ink]), style: s)
    }

    func table(_ rows: [[String]]) {
        let columns = rows.map(\.count).max() ?? 0
        guard columns > 0 else { return }
        let table = NSTextTable()
        table.numberOfColumns = columns
        table.collapsesBorders = true
        table.setContentWidth(100, type: .percentageValueType)

        for (r, row) in rows.enumerated() {
            for c in 0..<columns {
                let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                block.setWidth(0.6, type: .absoluteValueType, for: .border)
                block.setBorderColor(NSColor(white: 0.72, alpha: 1))
                block.setWidth(5, type: .absoluteValueType, for: .padding)
                if r == 0 { block.backgroundColor = NSColor(white: 0.94, alpha: 1) }
                let s = Self.style(after: 0, line: 2)
                s.textBlocks = [block]
                let font = r == 0 ? NSFont.boldSystemFont(ofSize: 11) : NSFont.systemFont(ofSize: 11)
                let text = c < row.count ? row[c] : ""
                append(MarkdownRenderer.inline(text, font: font), style: s)
            }
        }
        append(NSAttributedString(string: "", attributes: [.font: NSFont.systemFont(ofSize: 4)]), style: Self.style(after: 6))
    }

    func rule() {
        let block = NSTextBlock()
        block.setWidth(0.8, type: .absoluteValueType, for: .border, edge: .maxY)
        block.setBorderColor(NSColor(white: 0.8, alpha: 1), for: .maxY)
        block.setWidth(10, type: .absoluteValueType, for: .margin, edge: .maxY)
        let s = Self.style(after: 0, line: 0)
        s.textBlocks = [block]
        append(NSAttributedString(string: "\u{200B}", attributes: [.font: NSFont.systemFont(ofSize: 4)]), style: s)
    }

    func image(alt: String, src: String) {
        let lower = src.lowercased()
        var image: NSImage?
        if !lower.hasPrefix("http://"), !lower.hasPrefix("https://") {
            let decoded = src.removingPercentEncoding ?? src
            let url = decoded.hasPrefix("/")
                ? URL(fileURLWithPath: decoded)
                : (base ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent(decoded)
            image = NSImage(contentsOf: url)
        }
        let s = Self.style(after: 10)
        s.alignment = .center
        if let image {
            let attachment = NSTextAttachment()
            attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
            append(NSAttributedString(attachment: attachment), style: s)
        } else {
            let label = alt.isEmpty ? "(그림)" : "(그림: \(alt))"
            append(NSAttributedString(string: label, attributes: [.font: body, .foregroundColor: MarkdownRenderer.muted]), style: s)
        }
    }
}
