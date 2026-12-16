import CoreGraphics
import EngramCore
import Foundation
import PDFKit

#if os(macOS)
import AppKit
public typealias PlatformColor = NSColor
#else
import UIKit
public typealias PlatformColor = UIColor
#endif

extension PlatformColor {
    public convenience init(_ c: RGBA) {
        #if os(macOS)
        self.init(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
        #else
        self.init(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
        #endif
    }
}

/// 형광펜 주석 만들기 — 맥과 iPad 가 똑같이 만들어서 어느 쪽에서 칠했든 서로 알아본다
public enum PDFHighlights {
    public typealias Placed = (annotation: PDFAnnotation, page: PDFPage)

    /// 선택 영역을 줄마다 형광펜 주석으로 만든다 (같은 묶음 ID). 아직 페이지에 붙이지는 않는다.
    /// 첫 페이지와 그 페이지에서 칠한 곳 전체를 같이 돌려준다 (카드 위치).
    public static func annotations(for sel: PDFSelection, mark: Mark, id gid: UUID)
        -> (items: [Placed], page: PDFPage?, rect: CGRect) {
        let tag = EngramTag(kind: .highlight, mark: mark, id: gid).string
        let color = PlatformColor(mark.highlightRGBA)
        var items: [Placed] = []
        var firstPage: PDFPage?
        var firstRect = CGRect.null

        for line in sel.selectionsByLine() {
            for page in line.pages {
                let b = line.bounds(for: page)
                guard b.width > 0.5, b.height > 0.5 else { continue }
                let a = PDFAnnotation(bounds: b, forType: .highlight, withProperties: nil)
                a.color = color
                a.quadrilateralPoints = [
                    point(0, b.height), point(b.width, b.height), point(0, 0), point(b.width, 0),
                ]
                a.userName = tag
                items.append((a, page))
                if firstPage == nil { firstPage = page }
                if page == firstPage { firstRect = firstRect.union(b) }
            }
        }
        return (items, firstPage, firstRect)
    }

    /// 칠한 낱말이 들어 있는 문장 (빈칸 카드 앞면). 같은 말이 페이지에 여러 번 나와도 칠한 자리의 문장.
    public static func sentence(for sel: PDFSelection, on page: PDFPage, answer: String) -> String? {
        let pageText = page.string ?? ""
        var range = NSRange(location: NSNotFound, length: 0)
        for i in 0..<sel.numberOfTextRanges(on: page) {
            let r = sel.range(at: i, on: page)
            guard r.location != NSNotFound, r.length > 0 else { continue }
            range = range.location == NSNotFound ? r : NSUnionRange(range, r)
        }
        return TextContext.sentence(around: range, in: pageText)
            ?? TextContext.sentence(containing: answer, in: pageText)
    }

    /// 묶음 ID 가 같은 주석 (한 번 칠한 여러 줄)
    public static func annotations(withID id: UUID, in document: PDFDocument) -> [Placed] {
        var out: [Placed] = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for a in page.annotations where EngramTag(a.userName)?.id == id {
                out.append((a, page))
            }
        }
        return out
    }

    private static func point(_ x: CGFloat, _ y: CGFloat) -> NSValue {
        #if os(macOS)
        NSValue(point: NSPoint(x: x, y: y))
        #else
        NSValue(cgPoint: CGPoint(x: x, y: y))
        #endif
    }
}
