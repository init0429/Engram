import EngramCore
import PencilKit
import UIKit
import Vision

/// 연습장에 펜슬로 쓴 답을 글자로 읽는다 (기기 안 Vision, 한국어·영어). 밖으로 보내지 않는다.
enum HandwritingReader {
    /// 인식 후보: 줄마다 몇 개, 그리고 위에서 아래로 줄을 이어 붙인 것
    static func read(_ drawing: PKDrawing) async -> [String] {
        guard !drawing.strokes.isEmpty, let image = render(drawing) else { return [] }
        return await Task.detached(priority: .userInitiated) { recognize(image) }.value
    }

    /// 흰 바탕에 검은 글씨로 (어두운 화면에서도 인식이 되게)
    static func render(_ drawing: PKDrawing) -> CGImage? {
        let bounds = drawing.bounds.insetBy(dx: -24, dy: -24)
        guard bounds.width > 4, bounds.height > 4 else { return nil }
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: bounds, scale: 2)
        }
        guard let ink else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = ink.scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: ink.size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: ink.size))
            ink.draw(at: .zero)
        }
        return image.cgImage
    }

    private static func recognize(_ image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        // 정답과 견줄 것이라 고쳐 쓰지 않은 그대로가 낫다
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return []
        }
        let lines = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var out: [String] = []
        for line in lines {
            out += line.topCandidates(3).map(\.string)
        }
        let joined = lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        if lines.count > 1, !joined.isEmpty { out.append(joined) }
        return out
    }
}
