import AppKit
import CoreText
import PDFKit

/// 스캔본처럼 글자가 없는 페이지에 보이지 않는 글자층을 깐다.
/// 페이지 내용은 그대로 다시 그리고, 그 위에 인식한 낱말을 투명 글자로 얹는다.
/// 그러면 형광펜·검색·빈칸 카드가 스캔본에서도 된다.
enum PageOCR {
    struct Result {
        /// 작업을 시작할 때의 페이지 번호
        let index: Int
        /// 글자층을 입힌 한 쪽짜리 PDF
        let data: Data
        let words: Int
    }

    static func hasText(_ page: PDFPage) -> Bool {
        !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 한 쪽을 읽어 글자층을 입힌 새 페이지를 만든다. 글자를 못 찾으면 nil.
    /// 백그라운드에서 부른다 (PDFKit 객체는 쓰지 않는다).
    static func process(_ document: CGPDFDocument, index: Int) -> Result? {
        guard let page = document.page(at: index + 1) else { return nil }
        let media = page.getBoxRect(.mediaBox)
        guard media.width > 1, media.height > 1 else { return nil }
        let crop = page.getBoxRect(.cropBox)
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360

        guard let image = render(page, media: media, rotation: rotation) else { return nil }
        let words = OCR.words(in: image)
        guard !words.isEmpty else { return nil }

        let data = NSMutableData()
        var box = media
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        let info: [String: Any] = [
            kCGPDFContextMediaBox as String: rectData(media),
            kCGPDFContextCropBox as String: rectData(crop.isNull || crop.isEmpty ? media : crop),
        ]
        ctx.beginPDFPage(info as CFDictionary)
        ctx.drawPDFPage(page)
        drawWords(words, in: ctx, media: media, rotation: rotation)
        ctx.endPDFPage()
        ctx.closePDF()
        return Result(index: index, data: data as Data, words: words.count)
    }

    private static func rectData(_ r: CGRect) -> CFData {
        var rect = r
        return withUnsafeBytes(of: &rect) { Data($0) } as CFData
    }

    /// 화면에 보이는 방향으로 세운 그림 (돌려서 스캔한 페이지도 글자가 똑바로 서게)
    private static func render(_ page: CGPDFPage, media: CGRect, rotation: Int) -> CGImage? {
        let quarter = rotation == 90 || rotation == 270
        let upright = CGSize(width: quarter ? media.height : media.width,
                             height: quarter ? media.width : media.height)
        let scale = min(4, max(1.5, 2400 / max(upright.width, upright.height)))
        let w = Int((upright.width * scale).rounded())
        let h = Int((upright.height * scale).rounded())
        guard w > 0, h > 0, w * h <= 36_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        ctx.concatenate(uprightTransform(media.size, rotation: rotation))
        ctx.translateBy(x: -media.minX, y: -media.minY)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// 페이지 좌표 → 보이는 방향 좌표 (PDF 회전은 시계 방향)
    private static func uprightTransform(_ size: CGSize, rotation: Int) -> CGAffineTransform {
        let w = size.width, h = size.height
        switch rotation {
        case 90: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 180: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 270: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        default: return .identity
        }
    }

    /// 인식한 낱말을 제자리에 투명 글자로. 회전된 페이지면 글자도 같이 돌려서,
    /// 화면에서 볼 때 가로로 읽히게 한다 (그래야 선택·형광펜이 줄을 따라간다).
    private static func drawWords(_ words: [OCRWord], in ctx: CGContext, media: CGRect, rotation: Int) {
        let quarter = rotation == 90 || rotation == 270
        let uw = quarter ? media.height : media.width
        let uh = quarter ? media.width : media.height
        let pw = media.width, ph = media.height
        func toPage(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let p: CGPoint
            switch rotation {
            case 90: p = CGPoint(x: pw - y, y: x)
            case 180: p = CGPoint(x: pw - x, y: ph - y)
            case 270: p = CGPoint(x: y, y: ph - x)
            default: p = CGPoint(x: x, y: y)
            }
            return CGPoint(x: p.x + media.minX, y: p.y + media.minY)
        }
        let turn = CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 180)
        let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)

        ctx.saveGState()
        ctx.setTextDrawingMode(.invisible)
        for word in words {
            let x0 = word.box.minX * uw, y0 = word.box.minY * uh
            let bw = word.box.width * uw, bh = word.box.height * uh
            guard bw > 1, bh > 1, !word.text.isEmpty else { continue }
            let font = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, max(bh * 0.9, 2), nil)
            let text = NSAttributedString(string: word.text, attributes: [fontKey: font])
            let line = CTLineCreateWithAttributedString(text as CFAttributedString)
            let natural = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            guard natural > 0 else { continue }
            ctx.textMatrix = CGAffineTransform(scaleX: bw / natural, y: 1).concatenating(turn)
            ctx.textPosition = toPage(x0, y0 + bh * 0.2)
            CTLineDraw(line, ctx)
        }
        ctx.restoreGState()
    }
}
