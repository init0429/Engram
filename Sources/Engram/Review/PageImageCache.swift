import AppKit
import PDFKit

/// 카드용 페이지 조각 이미지. 원본 PDF 를 그대로 잘라 쓰므로 수식·그림·표도 깨지지 않는다.
final class PageImageCache {
    static let shared = PageImageCache()

    private var docs: [UUID: PDFDocument] = [:]
    private let images = NSCache<NSString, NSImage>()

    func reset() {
        docs.removeAll()
        images.removeAllObjects()
    }

    func image(for card: Card, masked: Bool) -> NSImage? {
        let key = "\(card.id.uuidString)-\(masked)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let doc = document(card.docID), let page = doc.page(at: card.page) else { return nil }
        // 그림 가리개는 같은 페이지의 다른 가리개도 덮는다 — 옆 이름표가 단서가 되지 않게 (전부 가리고 하나 맞히기)
        let others: [CGRect] = card.kind == .occlusion && card.problem == nil
            ? Store.shared.cards(docID: card.docID)
                .filter { $0.kind == .occlusion && $0.problem == nil && $0.page == card.page && $0.id != card.id }
                .compactMap(\.rect)
            : []
        let img = PageRenderer.render(page: page, focus: card.rect, mask: masked ? card.rect : nil,
                                      tint: card.tint, others: others, fullRow: card.kind == .cloze)
        images.setObject(img, forKey: key)
        return img
    }

    /// 페이지의 한 영역만 가리지 않고 잘라 낸 이미지 (문제 카드의 문제·풀이)
    func region(docID: UUID, page index: Int, rect: CGRect) -> NSImage? {
        let key = "\(docID.uuidString)-\(index)-\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let doc = document(docID), let page = doc.page(at: index) else { return nil }
        let img = PageRenderer.render(page: page, focus: rect, mask: nil, tint: .clear, tight: true)
        images.setObject(img, forKey: key)
        return img
    }

    private func document(_ id: UUID) -> PDFDocument? {
        if let d = docs[id] { return d }
        guard let rec = Store.shared.document(id),
              let url = Store.shared.resolvedURL(for: rec),
              let d = PDFDocument(url: url) else { return nil }
        docs[id] = d
        return d
    }
}

enum PageRenderer {
    /// 페이지 좌표(PDF) → 화면에 보이는 방향의 좌표. 회전된 페이지도 가림막이 제자리에 오도록.
    private static func display(_ r: CGRect, box: CGRect, rotation: Int) -> CGRect {
        let w = box.width, h = box.height
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch rotation {
            case 90: return CGPoint(x: y, y: w - x)
            case 180: return CGPoint(x: w - x, y: h - y)
            case 270: return CGPoint(x: h - y, y: x)
            default: return CGPoint(x: x, y: y)
            }
        }
        let a = map(r.minX - box.minX, r.minY - box.minY)
        let b = map(r.maxX - box.minX, r.maxY - box.minY)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// others: 함께 가려 둘 다른 영역 (앞면·뒷면 모두 회색으로 덮는다)
    /// tight: 영역 둘레를 조금만 남기고 자른다 (문제 영역처럼 그 자체를 보여 줄 때)
    static func render(page: PDFPage, focus: CGRect?, mask: CGRect?, tint: NSColor, others: [CGRect] = [],
                       fullRow: Bool = false, tight: Bool = false) -> NSImage {
        let box = page.bounds(for: .mediaBox)
        let rotation = ((page.rotation % 360) + 360) % 360
        let quarter = rotation == 90 || rotation == 270
        let pageSize = CGSize(width: quarter ? box.height : box.width, height: quarter ? box.width : box.height)
        let pageRect = CGRect(origin: .zero, size: pageSize)

        let scale: CGFloat = 2.5
        let full = page.thumbnail(of: NSSize(width: pageSize.width * scale, height: pageSize.height * scale), for: .mediaBox)
        let focusD = focus.map { display($0, box: box, rotation: rotation) }
        let maskD = mask.map { display($0, box: box, rotation: rotation) }
        let othersD = others.map { display($0, box: box, rotation: rotation) }

        var region = pageRect
        if let f = focusD, tight {
            region = f.insetBy(dx: -10, dy: -10).intersection(pageRect)
            if region.isNull || region.width < 4 || region.height < 4 { region = pageRect }
        } else if let f = focusD {
            let padX = max(f.width * 0.5, 90)
            let padY = max(f.height * 2.5, 80)
            region = f.insetBy(dx: -padX, dy: -padY)
            if region.width < 320 { region = region.insetBy(dx: -(320 - region.width) / 2, dy: 0) }
            // 글 한두 줄을 가린 카드는 그 줄을 페이지 너비 전체로 보여 준다.
            // 표나 "키워드: 설명"에서 설명만 칠해도 같은 줄의 키워드가 문제에 같이 보이게.
            if fullRow && f.height < 70 {
                region.origin.x = pageRect.minX
                region.size.width = pageRect.width
            }
            region = region.intersection(pageRect)
            if region.isNull || region.width < 4 || region.height < 4 { region = pageRect }
        }

        // 잘라낼 부분 (이미지 좌표는 위쪽이 0)
        var cut = full.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if let cg = cut {
            let px = CGFloat(cg.width) / pageSize.width
            let py = CGFloat(cg.height) / pageSize.height
            let crop = CGRect(x: region.minX * px, y: (pageSize.height - region.maxY) * py,
                              width: region.width * px, height: region.height * py)
                .integral
                .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            if !crop.isNull, crop.width >= 1, crop.height >= 1, let c = cg.cropping(to: crop) {
                cut = c
            } else {
                region = pageRect
            }
        } else {
            region = pageRect
        }

        let finalCut = cut
        let finalRegion = region
        let size = NSSize(width: region.width, height: region.height)
        return NSImage(size: size, flipped: false) { rect in
            let region = finalRegion
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.interpolationQuality = .high
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(rect)
            if let cut = finalCut {
                ctx.draw(cut, in: rect)
            } else {
                full.draw(in: rect)
            }

            for o in othersD {
                let r = o.offsetBy(dx: -region.minX, dy: -region.minY).insetBy(dx: -2, dy: -1.5)
                ctx.addPath(roundedPath(r, radius: 3))
                ctx.setFillColor(NSColor(white: 0.62, alpha: 1).cgColor)
                ctx.fillPath()
            }

            // 잘라내기에 실패해도 가림막은 반드시 그린다 (앞면에 답이 보이면 안 되므로)
            if let m = maskD {
                let r = m.offsetBy(dx: -region.minX, dy: -region.minY).insetBy(dx: -2, dy: -1.5)
                ctx.addPath(roundedPath(r, radius: 3))
                ctx.setFillColor(tint.cgColor)
                ctx.fillPath()
                if r.height >= 9 {
                    let fontSize = min(r.height * 0.7, 28)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
                        .foregroundColor: NSColor.white.withAlphaComponent(0.9),
                    ]
                    let q = NSAttributedString(string: "?", attributes: attrs)
                    let qs = q.size()
                    q.draw(at: NSPoint(x: r.midX - qs.width / 2, y: r.midY - qs.height / 2))
                }
            } else if let f = focusD {
                let r = f.offsetBy(dx: -region.minX, dy: -region.minY).insetBy(dx: -3, dy: -2)
                ctx.addPath(roundedPath(r, radius: 4))
                ctx.setStrokeColor(tint.cgColor)
                ctx.setLineWidth(2)
                ctx.strokePath()
            }
            return true
        }
    }
}

extension NSImage {
    /// PNG 데이터 (Anki 내보내기용)
    var pngData: Data? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}
