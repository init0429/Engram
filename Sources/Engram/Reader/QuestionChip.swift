import AppKit
import PDFKit

/// 질문·메모를 페이지 위에 보여 주는 칩.
/// 파일에는 다른 PDF 앱과 호환되는 표준 메모(Text) 주석으로 저장하고,
/// Engram 안에서는 그 주석을 숨긴 채 이 칩을 대신 그린다. 저장 직전에 떼어낸다.
final class QuestionChip: PDFAnnotation {
    var groupID: UUID?
    /// 실제로 파일에 저장되는 메모 주석
    var source: PDFAnnotation?
    var question = ""
    var hasAnswer = false
    /// 끌고 있는 중 — 그림자를 키워 "들려 있다"는 느낌
    var lifted = false

    static let height: CGFloat = 18
    static let textFont = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    static let cardTint = NSColor(srgbRed: 0.47, green: 0.30, blue: 0.86, alpha: 1)
    static let noteTint = NSColor(srgbRed: 0.90, green: 0.60, blue: 0.05, alpha: 1)

    static func size(for question: String) -> CGSize {
        let w = (question as NSString).size(withAttributes: [.font: textFont]).width
        return CGSize(width: min(max(w + height + 14, 60), 220), height: height)
    }

    var tint: NSColor { hasAnswer ? Self.cardTint : Self.noteTint }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let r = bounds
        let shape = roundedPath(r, radius: r.height / 2)

        // 바탕: 흰 판 + 그림자 → 어떤 페이지 위에서도 또렷하게
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: lifted ? -2 : -0.8),
                          blur: lifted ? 6 : 2.5,
                          color: NSColor.black.withAlphaComponent(lifted ? 0.3 : 0.18).cgColor)
        context.addPath(shape)
        context.setFillColor(NSColor.white.cgColor)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(shape)
        context.setFillColor(tint.withAlphaComponent(0.12).cgColor)
        context.fillPath()
        context.addPath(shape)
        context.setStrokeColor(tint.withAlphaComponent(lifted ? 0.95 : 0.55).cgColor)
        context.setLineWidth(lifted ? 1 : 0.7)
        context.strokePath()

        // 왼쪽 동그라미 배지
        let d = r.height - 5
        let badge = CGRect(x: r.minX + 2.5, y: r.minY + 2.5, width: d, height: d)
        context.setFillColor(tint.cgColor)
        context.fillEllipse(in: badge)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        let glyph = NSAttributedString(string: hasAnswer ? "?" : "✎", attributes: [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .heavy),
            .foregroundColor: NSColor.white,
        ])
        let gs = glyph.size()
        glyph.draw(at: CGPoint(x: badge.midX - gs.width / 2, y: badge.midY - gs.height / 2))

        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: question, attributes: [
            .font: Self.textFont,
            .foregroundColor: NSColor(white: 0.13, alpha: 1),
            .paragraphStyle: para,
        ])
        let lineH = ceil(Self.textFont.ascender - Self.textFont.descender) + 1
        let textRect = CGRect(x: badge.maxX + 4, y: r.midY - lineH / 2,
                              width: max(r.maxX - badge.maxX - 10, 4), height: lineH)
        text.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}
