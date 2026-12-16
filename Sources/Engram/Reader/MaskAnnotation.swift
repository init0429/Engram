import AppKit
import PDFKit

/// 화면에만 존재하는 임시 주석. 파일에는 절대 저장되지 않는다(저장 직전에 떼어낸다).
/// - mask: 가리기 모드에서 형광펜·가리개 영역을 덮는 판
/// - flash: 복습에서 원문으로 점프했을 때 위치를 알려주는 테두리
final class MaskAnnotation: PDFAnnotation {
    enum Style { case mask, flash }

    var groupID: UUID?
    var style: Style = .mask
    /// 가리기 모드에서 확인(공개)한 상태 — 점선 테두리만 남아 다시 누르면 가릴 수 있음을 알려 준다
    var revealed = false

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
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
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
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
            context.setStrokeColor(NSColor.systemOrange.cgColor)
            context.setLineWidth(2.5)
            context.addPath(roundedPath(r, radius: 5))
            context.strokePath()
        }
        context.restoreGState()
    }
}
