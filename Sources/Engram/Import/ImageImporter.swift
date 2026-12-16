import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

struct OCRWord {
    let text: String
    /// 0~1 로 정규화된 위치, 아래쪽이 0 (Vision 기준 = PDF 기준)
    let box: CGRect
}

struct PreparedImagePage {
    let image: CGImage
    let pageSize: CGSize
    let words: [OCRWord]
}

/// 사진·스크린샷을 페이지로 만든다. 글자를 인식해 보이지 않는 글자층을 깔아 두면
/// 형광펜·검색·빈칸 카드가 사진에서도 그대로 된다.
enum ImageImporter {
    @MainActor
    static func build(_ urls: [URL], progress: @escaping (String) -> Void) async throws -> PDFDocument {
        let recognize = StudySettings.shared.recognizeText
        var pages: [PreparedImagePage] = []
        for (index, url) in urls.enumerated() {
            let step = "(\(index + 1)/\(urls.count))"
            progress(recognize ? "사진 속 글자 읽는 중… \(step)" : "사진 넣는 중… \(step)")
            let page = await Task.detached(priority: .userInitiated) {
                ImageImporter.prepare(url, recognize: recognize)
            }.value
            if let page { pages.append(page) }
        }
        guard !pages.isEmpty else {
            throw ImportError.unreadable(urls.first?.lastPathComponent ?? "사진")
        }
        guard let data = compose(pages), let doc = PDFDocument(data: data) else {
            throw ImportError.failed("PDF를 만들지 못했어요.")
        }
        return doc
    }

    static func prepare(_ url: URL, recognize: Bool) -> PreparedImagePage? {
        guard let oriented = loadOriented(url), let flat = flattened(oriented) else { return nil }
        let words = recognize ? OCR.words(in: flat) : []

        // 사진은 JPEG 로 넣어 용량을 줄이고, 스크린샷은 선명하게 그대로 넣는다
        let ext = url.pathExtension.lowercased()
        let isPhoto = ["jpg", "jpeg", "heic", "heif"].contains(ext) || flat.width * flat.height > 4_000_000
        let drawable = isPhoto ? (jpegBacked(flat) ?? flat) : flat

        let w = CGFloat(flat.width), h = CGFloat(flat.height)
        var pageW: CGFloat = w > h ? 842 : 595
        var pageH = pageW * h / w
        if pageH > 14_000 {
            pageW *= 14_000 / pageH
            pageH = 14_000
        }
        return PreparedImagePage(image: drawable, pageSize: CGSize(width: pageW, height: pageH), words: words)
    }

    /// 사진의 회전 정보(EXIF)를 반영하고, 너무 큰 사진은 줄여서 읽는다
    static func loadOriented(_ url: URL, maxPixel: Int = 2600) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// 투명한 부분은 흰 바탕으로
    static func flattened(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }

    static func jpegBacked(_ image: CGImage, quality: CGFloat = 0.82) -> CGImage? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest), let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func compose(_ pages: [PreparedImagePage]) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        for page in pages {
            var box = CGRect(origin: .zero, size: page.pageSize)
            let boxData = withUnsafeBytes(of: &box) { Data($0) }
            let info = [kCGPDFContextMediaBox as String: boxData as CFData] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.interpolationQuality = .high
            ctx.draw(page.image, in: box)
            drawInvisibleText(page.words, in: ctx, size: page.pageSize)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// 인식한 낱말을 제자리에 투명 글자로 깐다
    private static func drawInvisibleText(_ words: [OCRWord], in ctx: CGContext, size: CGSize) {
        guard !words.isEmpty else { return }
        ctx.saveGState()
        ctx.setTextDrawingMode(.invisible)
        for word in words {
            let r = CGRect(x: word.box.minX * size.width, y: word.box.minY * size.height,
                           width: word.box.width * size.width, height: word.box.height * size.height)
            guard r.width > 1, r.height > 1, !word.text.isEmpty else { continue }
            let fontSize = max(r.height * 0.9, 2)
            let font = NSFont(name: "AppleSDGothicNeo-Regular", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
            let text = NSAttributedString(string: word.text, attributes: [.font: font])
            let line = CTLineCreateWithAttributedString(text as CFAttributedString)
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            guard width > 0 else { continue }
            ctx.textMatrix = CGAffineTransform(scaleX: r.width / width, y: 1)
            ctx.textPosition = CGPoint(x: r.minX, y: r.minY + r.height * 0.2)
            CTLineDraw(line, ctx)
        }
        ctx.restoreGState()
    }
}

enum OCR {
    /// 한국어·영어 글자를 낱말 단위 위치와 함께 읽는다
    static func words(in image: CGImage) -> [OCRWord] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ko-KR", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            request.recognitionLanguages = ["en-US"]
            guard (try? handler.perform([request])) != nil else { return [] }
        }

        var out: [OCRWord] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let string = candidate.string
            var placed = false
            for word in string.split(separator: " ", omittingEmptySubsequences: true) {
                let range = word.startIndex..<word.endIndex
                if let box = try? candidate.boundingBox(for: range)?.boundingBox, box.width > 0, box.height > 0 {
                    out.append(OCRWord(text: String(word), box: box))
                    placed = true
                }
            }
            if !placed {
                out.append(OCRWord(text: string, box: observation.boundingBox))
            }
        }
        return out
    }
}
