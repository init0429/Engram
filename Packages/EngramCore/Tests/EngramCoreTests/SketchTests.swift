#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import EngramCore

@Suite("그려서 떠올리기: 쪽 좌표 ↔ 그림판 좌표")
struct SketchTests {
    // 쪽 좌표: 원점 왼쪽 아래. 가로 200, 세로 100 인 그림 영역
    let region = CGRect(x: 100, y: 500, width: 200, height: 100)

    @Test("영역을 비율대로 그림판 가운데에 맞추고, 위·아래를 뒤집는다")
    func fitsAndFlips() throws {
        let m = try #require(SketchMapping(region: region, canvas: CGSize(width: 400, height: 400)))
        #expect(m.scale == 2)
        #expect(m.fitted == CGRect(x: 0, y: 100, width: 400, height: 200))
        // 쪽의 왼쪽 위(minX, maxY)가 그림판 영역의 왼쪽 위
        #expect(m.toCanvas(CGPoint(x: 100, y: 600)) == CGPoint(x: 0, y: 100))
        // 쪽의 오른쪽 아래(maxX, minY)가 그림판 영역의 오른쪽 아래
        #expect(m.toCanvas(CGPoint(x: 300, y: 500)) == CGPoint(x: 400, y: 300))
        #expect(m.toCanvas(region) == m.fitted)
        // 세로가 긴 그림판이 아니라 가로가 긴 그림판이면 세로에 맞춘다
        let wide = try #require(SketchMapping(region: region, canvas: CGSize(width: 1000, height: 300)))
        #expect(wide.scale == 3)
        #expect(wide.fitted == CGRect(x: 200, y: 0, width: 600, height: 300))
    }

    @Test("그림판 → 쪽 → 그림판으로 돌아오면 같은 점")
    func roundTrip() throws {
        let m = try #require(SketchMapping(region: region, canvas: CGSize(width: 523, height: 377)))
        for p in [CGPoint(x: 100, y: 500), CGPoint(x: 187.5, y: 543.25), CGPoint(x: 300, y: 600)] {
            let back = m.toPage(m.toCanvas(p))
            #expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
        }
    }

    @Test("그림판 크기가 바뀌면 그린 선이 쪽의 같은 자리로 옮겨진다")
    func resize() throws {
        let old = try #require(SketchMapping(region: region, canvas: CGSize(width: 400, height: 400)))
        let new = try #require(SketchMapping(region: region, canvas: CGSize(width: 900, height: 300)))
        let r = SketchMapping.resize(from: old, to: new)
        for p in [CGPoint(x: 120, y: 510), CGPoint(x: 250, y: 590)] {
            let q = old.toCanvas(p)
            let moved = CGPoint(x: q.x * r.scale + r.dx, y: q.y * r.scale + r.dy)
            let expected = new.toCanvas(p)
            #expect(abs(moved.x - expected.x) < 1e-9 && abs(moved.y - expected.y) < 1e-9)
            #if canImport(CoreGraphics)
            let viaTransform = q.applying(SketchMapping.transform(from: old, to: new))
            #expect(abs(viaTransform.x - expected.x) < 1e-9 && abs(viaTransform.y - expected.y) < 1e-9)
            #endif
        }
    }

    @Test("그릴 영역: 둘레를 넓히고 쪽 안으로 자르며, 이상한 영역이면 쪽 전체")
    func area() {
        let page = CGRect(x: 0, y: 0, width: 600, height: 800)
        #expect(SketchRegion.area(card: CGRect(x: 100, y: 100, width: 50, height: 40), page: page)
            == CGRect(x: 90, y: 90, width: 70, height: 60))
        #expect(SketchRegion.area(card: CGRect(x: -20, y: 790, width: 100, height: 40), page: page)
            == CGRect(x: 0, y: 780, width: 90, height: 20))
        #expect(SketchRegion.area(card: CGRect(x: 900, y: 900, width: 10, height: 10), page: page) == page)
        #expect(SketchMapping(region: .zero, canvas: CGSize(width: 10, height: 10)) == nil)
        #expect(SketchMapping(region: region, canvas: .zero) == nil)
    }

    @Test("그릴 수 있는 카드와 안내는 저장했다 읽어도 남는다")
    func sketchField() throws {
        var card = Card(id: UUID(), docID: UUID(), page: 0, kind: .occlusion, prompt: "", answer: "",
                        rect: CGRect(x: 1, y: 2, width: 30, height: 40), sketch: "세포 소기관 위치와 이름")
        #expect(SketchRegion.canSketch(card))
        let decoded = try JSONDecoder().decode(Card.self, from: JSONEncoder().encode(card))
        #expect(decoded.sketch == "세포 소기관 위치와 이름")
        card.problem = ProblemSpec(answerKind: .selfCheck)
        #expect(!SketchRegion.canSketch(card))
        // 예전 저장 파일(안내 없음)도 읽힌다
        let old = Data(#"{"id":"\#(UUID().uuidString)","docID":"\#(UUID().uuidString)","page":0,"kind":"occlusion","prompt":"","answer":"","createdAt":0,"srs":{}}"#.utf8)
        _ = try? JSONDecoder().decode(Card.self, from: old)
    }
}
