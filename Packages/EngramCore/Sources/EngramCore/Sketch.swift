#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// 그려서 떠올리기 (v0.11, iPad): 가리개 카드가 가린 그림을 기억해서 그린 다음 원본과 겹쳐 본다.
// 그리기는 요약하기보다 낫지만, 무엇을 그릴지 안내가 있어야 효과가 있다 (Fiorella & Zhang 2018).

/// PDF 쪽 좌표(원점 왼쪽 아래)의 영역과 그림판 좌표(원점 왼쪽 위)를 오간다.
/// 영역은 비율을 지켜 그림판 가운데에 맞춘다. 원본을 겹칠 때도 같은 자리에 놓으므로 선과 원본이 맞는다.
public struct SketchMapping: Equatable, Sendable {
    /// 쪽 좌표의 영역
    public let region: CGRect
    /// 그림판 크기
    public let canvas: CGSize
    /// 쪽 1포인트가 그림판 몇 포인트인지
    public let scale: CGFloat
    /// 그림판 안에서 영역이 차지하는 사각형
    public let fitted: CGRect

    public init?(region: CGRect, canvas: CGSize) {
        let region = region.standardized
        guard !region.isNull, region.width > 0, region.height > 0, canvas.width > 0, canvas.height > 0 else { return nil }
        self.region = region
        self.canvas = canvas
        let scale = min(canvas.width / region.width, canvas.height / region.height)
        self.scale = scale
        let size = CGSize(width: region.width * scale, height: region.height * scale)
        fitted = CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2,
                        width: size.width, height: size.height)
    }

    public func toCanvas(_ p: CGPoint) -> CGPoint {
        CGPoint(x: fitted.minX + (p.x - region.minX) * scale,
                y: fitted.minY + (region.maxY - p.y) * scale)
    }

    public func toPage(_ q: CGPoint) -> CGPoint {
        CGPoint(x: region.minX + (q.x - fitted.minX) / scale,
                y: region.maxY - (q.y - fitted.minY) / scale)
    }

    public func toCanvas(_ r: CGRect) -> CGRect {
        let a = toCanvas(CGPoint(x: r.minX, y: r.minY))
        let b = toCanvas(CGPoint(x: r.maxX, y: r.maxY))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// 그림판 크기가 바뀌었을 때(화면 돌리기) 이미 그린 선을 옮기는 배율과 이동. 같은 쪽 자리에 그대로 남는다.
    /// q' = q × scale + (dx, dy)
    public static func resize(from old: SketchMapping, to new: SketchMapping) -> (scale: CGFloat, dx: CGFloat, dy: CGFloat) {
        let k = new.scale / old.scale
        // q' = new.fitted.origin + (q - old.fitted.origin) * k
        return (k, new.fitted.minX - old.fitted.minX * k, new.fitted.minY - old.fitted.minY * k)
    }

    #if canImport(CoreGraphics)
    /// `resize` 를 그림(PencilKit)에 바로 쓰는 변환. Linux Foundation 에는 CGAffineTransform 이 없다.
    public static func transform(from old: SketchMapping, to new: SketchMapping) -> CGAffineTransform {
        let r = resize(from: old, to: new)
        return CGAffineTransform(a: r.scale, b: 0, c: 0, d: r.scale, tx: r.dx, ty: r.dy)
    }
    #endif
}

public enum SketchRegion {
    /// 그릴 영역: 카드 영역 둘레를 조금 넓히고 쪽 안으로 자른다. 너무 작거나 쪽 밖이면 쪽 전체.
    public static func area(card: CGRect, page: CGRect, padding: CGFloat = 10) -> CGRect {
        let area = card.standardized.insetBy(dx: -padding, dy: -padding).intersection(page)
        if area.isNull || area.width < 4 || area.height < 4 { return page }
        return area
    }

    /// 안내를 따로 적지 않았을 때
    public static let defaultGuide = "큰 틀부터 그려요: 전체 모양 → 각 부분과 이름표 → 화살표와 관계. 다 그리면 원본과 겹쳐 봐요."

    /// 그릴 수 있는 카드: 문제가 아닌 가리개 카드
    public static func canSketch(_ card: Card) -> Bool {
        card.kind == .occlusion && card.problem == nil && card.rect != nil
    }
}
