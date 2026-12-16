import AppKit
import PDFKit

/// 코드로 벡터 PDF 를 만든다 (튜토리얼 문서, 필기 페이지).
/// 글자는 실제 텍스트로 들어가므로 선택·형광펜·검색이 된다.
enum PDFComposer {
    static let a4 = CGSize(width: 595, height: 842)

    static func make(size: CGSize, pages: [(CGSize) -> Void]) -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        for draw in pages {
            ctx.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSColor.white.setFill()
            NSBezierPath(rect: box).fill()
            draw(size)
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}

/// 위에서부터 차례로 내려가며 쓰는 간단한 조판기
struct PageWriter {
    let size: CGSize
    var top: CGFloat = 64
    let margin: CGFloat = 60

    var width: CGFloat { size.width - margin * 2 }

    /// 위쪽 기준 좌표 → PDF(아래쪽 기준) 좌표
    func rect(top t: CGFloat, height h: CGFloat, x: CGFloat? = nil, width w: CGFloat? = nil) -> CGRect {
        CGRect(x: x ?? margin, y: size.height - t - h, width: w ?? width, height: h)
    }

    static func attributed(_ s: String, _ font: NSFont, _ color: NSColor, lineSpacing: CGFloat = 5,
                           align: NSTextAlignment = .left) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = lineSpacing
        p.alignment = align
        return NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }

    static func height(of str: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(str.boundingRect(with: NSSize(width: width, height: 10_000),
                              options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 2
    }

    @discardableResult
    mutating func text(_ s: String, font: NSFont, color: NSColor = NSColor(white: 0.12, alpha: 1),
                       after: CGFloat = 10, lineSpacing: CGFloat = 5) -> CGRect {
        let str = Self.attributed(s, font, color, lineSpacing: lineSpacing)
        let h = Self.height(of: str, width: width)
        let r = rect(top: top, height: h)
        str.draw(in: r)
        top += h + after
        return r
    }

    /// 상자 안에 글을 쓴다 (연습 대상 표시용)
    @discardableResult
    mutating func box(_ s: String, font: NSFont, stroke: NSColor, fill: NSColor? = nil,
                      dashed: Bool = true, after: CGFloat = 16) -> CGRect {
        let pad: CGFloat = 14
        let str = Self.attributed(s, font, NSColor(white: 0.08, alpha: 1), lineSpacing: 7)
        let h = Self.height(of: str, width: width - pad * 2)
        let outer = rect(top: top, height: h + pad * 2)
        let path = NSBezierPath(roundedRect: outer, xRadius: 10, yRadius: 10)
        if let fill {
            fill.setFill()
            path.fill()
        }
        stroke.setStroke()
        path.lineWidth = 1.2
        if dashed {
            let dash: [CGFloat] = [5, 4]
            path.setLineDash(dash, count: 2, phase: 0)
        }
        path.stroke()
        str.draw(in: outer.insetBy(dx: pad, dy: pad))
        top += outer.height + after
        return outer
    }

    mutating func space(_ v: CGFloat) { top += v }
}

// MARK: - 필기 페이지

enum NotePaper {
    /// 필기 페이지임을 알아보기 위한 보이지 않는 표식 (텍스트로 들어가 파일을 옮겨도 남는다)
    static let marker = "engram-note-page"

    enum Style: String, CaseIterable, Identifiable {
        case blank, grid, lined, dots

        var id: String { rawValue }

        var label: String {
            switch self {
            case .blank: return "빈 페이지"
            case .grid: return "모눈 페이지"
            case .lined: return "줄 노트"
            case .dots: return "점 노트"
            }
        }

        var symbol: String {
            switch self {
            case .blank: return "doc"
            case .grid: return "squareshape.split.3x3"
            case .lined: return "list.bullet.rectangle"
            case .dots: return "circle.grid.3x3"
            }
        }
    }

    static func page(size: CGSize, style: Style) -> (PDFDocument, PDFPage)? {
        guard let data = PDFComposer.make(size: size, pages: [{ sz in
            draw(style, in: CGRect(origin: .zero, size: sz))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 2),
                .foregroundColor: NSColor.white,
            ]
            (marker as NSString).draw(at: CGPoint(x: 2, y: 2), withAttributes: attrs)
        }]),
              let doc = PDFDocument(data: data),
              let page = doc.page(at: 0) else { return nil }
        return (doc, page)
    }

    /// 모눈·줄·점 배경 (튜토리얼 연습 칸에도 재사용)
    static func draw(_ style: Style, in area: CGRect) {
        let line = NSColor(srgbRed: 0.80, green: 0.84, blue: 0.90, alpha: 1)
        switch style {
        case .blank:
            break
        case .grid:
            let step: CGFloat = 18
            let path = NSBezierPath()
            var x = area.minX + step
            while x < area.maxX { path.move(to: CGPoint(x: x, y: area.minY)); path.line(to: CGPoint(x: x, y: area.maxY)); x += step }
            var y = area.minY + step
            while y < area.maxY { path.move(to: CGPoint(x: area.minX, y: y)); path.line(to: CGPoint(x: area.maxX, y: y)); y += step }
            line.setStroke()
            path.lineWidth = 0.4
            path.stroke()
        case .lined:
            let step: CGFloat = 26
            let path = NSBezierPath()
            var y = area.maxY - 64
            while y > area.minY + 30 {
                path.move(to: CGPoint(x: area.minX + 36, y: y))
                path.line(to: CGPoint(x: area.maxX - 36, y: y))
                y -= step
            }
            line.setStroke()
            path.lineWidth = 0.6
            path.stroke()
        case .dots:
            let step: CGFloat = 18
            line.setFill()
            var y = area.minY + step
            while y < area.maxY {
                var x = area.minX + step
                while x < area.maxX {
                    NSBezierPath(ovalIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)).fill()
                    x += step
                }
                y += step
            }
        }
    }
}
