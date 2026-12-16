import AppKit
import PDFKit

/// 도구별 마우스·태블릿 입력을 받아 ReaderController 에 넘기는 PDFView.
final class StudyPDFView: PDFView {
    weak var controller: ReaderController?

    private var inkPoints: [CGPoint] = []
    private var activePage: PDFPage?
    private var dragStart: CGPoint?
    private var tracking = false
    /// 이번 획에 실제로 쓰이는 도구 (태블릿 펜이면 선택 도구에서도 펜, 펜 뒤쪽이면 지우개)
    private var strokeTool: Tool = .select
    private var stylusIsEraser = false
    // 질문 칩 끌기
    private var draggingChip: QuestionChip?
    private var chipGrab = CGPoint.zero
    private var chipStart = CGPoint.zero
    private var chipMoved = false

    private func locate(_ event: NSEvent) -> (page: PDFPage, point: CGPoint)? {
        let viewPoint = convert(event.locationInWindow, from: nil)
        guard let pg = page(for: viewPoint, nearest: true) else { return nil }
        return (pg, convert(viewPoint, to: pg))
    }

    private func point(_ event: NSEvent, on pg: PDFPage) -> CGPoint {
        convert(convert(event.locationInWindow, from: nil), to: pg)
    }

    override var acceptsFirstResponder: Bool { true }

    // MARK: 태블릿 펜

    override func tabletProximity(with event: NSEvent) {
        stylusIsEraser = event.isEnteringProximity && event.pointingDeviceType == .eraser
        super.tabletProximity(with: event)
    }

    private func effectiveTool(for event: NSEvent, base: Tool) -> Tool {
        guard event.subtype == .tabletPoint else { return base }
        if stylusIsEraser { return .eraser }
        if base == .select, PenSettings.shared.stylusAutoPen { return .pen }
        return base
    }

    // MARK: 마우스

    override func mouseDown(with event: NSEvent) {
        guard let c = controller else {
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)

        strokeTool = effectiveTool(for: event, base: c.tool)

        // 질문 칩: 선택·질문 도구로 누르면 고치기, 끌면 옮기기
        if strokeTool == .select || strokeTool == .question,
           let hit = locate(event), let chip = c.chip(at: hit.point, on: hit.page) {
            draggingChip = chip
            activePage = hit.page
            chipStart = chip.bounds.origin
            chipGrab = CGPoint(x: hit.point.x - chip.bounds.minX, y: hit.point.y - chip.bounds.minY)
            chipMoved = false
            tracking = true
            NSCursor.closedHand.set()
            return
        }

        // 가리기 모드: 선택·형광펜 도구로 가림막을 누르면 숨김 ↔ 확인.
        // 펜·지우개·가리개·질문은 가림막 위에서도 원래대로 동작한다.
        if c.recallMode, strokeTool == .select || strokeTool == .highlight,
           let hit = locate(event), c.toggleMask(at: hit.point, on: hit.page) {
            return
        }
        switch strokeTool {
        case .select:
            super.mouseDown(with: event)

        case .highlight:
            // 스캔본 페이지는 칠할 글자가 없다 — 아무 반응 없이 끝나지 않게 이유를 알려 준다
            if let hit = locate(event), !c.pageHasText(hit.page) {
                c.showCoach(.noText, force: true)
                return
            }
            super.mouseDown(with: event)
            // PDFView 가 내부 추적 루프로 드래그를 처리했다면 여기서 이미 버튼이 떼어진 상태
            if NSEvent.pressedMouseButtons & 1 == 0 {
                c.highlightSelection()
            }

        case .pen:
            guard let hit = locate(event) else { return }
            activePage = hit.page
            inkPoints = [hit.point]
            tracking = true
            c.updateLiveInk(inkPoints, on: hit.page)

        case .eraser:
            tracking = true
            if let hit = locate(event) {
                c.erase(at: hit.point, on: hit.page)
            }

        case .occlusion, .problem:
            guard let hit = locate(event) else { return }
            activePage = hit.page
            dragStart = hit.point
            tracking = true

        case .question:
            if let hit = locate(event) {
                c.requestQuestion(at: hit.point, on: hit.page)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let c = controller, tracking else {
            super.mouseDragged(with: event)
            return
        }
        if let chip = draggingChip, let pg = activePage {
            let p = point(event, on: pg)
            let origin = CGPoint(x: p.x - chipGrab.x, y: p.y - chipGrab.y)
            if !chipMoved, hypot(origin.x - chipStart.x, origin.y - chipStart.y) > 2 { chipMoved = true }
            if chipMoved { c.previewChip(chip, origin: origin, on: pg) }
            return
        }
        switch strokeTool {
        case .pen:
            guard let pg = activePage else { return }
            let p = point(event, on: pg)
            if let last = inkPoints.last, hypot(p.x - last.x, p.y - last.y) < 0.6 { return }
            inkPoints.append(p)
            c.updateLiveInk(inkPoints, on: pg)

        case .eraser:
            if let hit = locate(event) {
                c.erase(at: hit.point, on: hit.page)
            }

        case .occlusion, .problem:
            guard let pg = activePage, let s = dragStart else { return }
            c.updateLiveRect(from: s, to: point(event, on: pg), on: pg, problem: strokeTool == .problem)

        default:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let c = controller else {
            super.mouseUp(with: event)
            return
        }
        if let chip = draggingChip {
            tracking = false
            draggingChip = nil
            if chipMoved {
                c.commitChipMove(chip)
            } else if let pg = activePage {
                c.cancelChipLift(chip, on: pg)
                c.editQuestion(chip, on: pg)
            }
            activePage = nil
            NSCursor.arrow.set()
            return
        }
        if tracking {
            tracking = false
            switch strokeTool {
            case .pen:
                if let pg = activePage { c.commitInk(inkPoints, on: pg) }
                inkPoints = []
            case .occlusion:
                if let pg = activePage, let s = dragStart {
                    c.commitOcclusion(from: s, to: point(event, on: pg), on: pg)
                }
                dragStart = nil
            case .problem:
                if let pg = activePage, let s = dragStart {
                    c.commitProblem(from: s, to: point(event, on: pg), on: pg)
                }
                dragStart = nil
            default:
                break
            }
            activePage = nil
            return
        }
        super.mouseUp(with: event)
        if strokeTool == .highlight {
            c.highlightSelection()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard let c = controller else { return }
        if c.tool == .select || c.tool == .question {
            let vp = convert(event.locationInWindow, from: nil)
            if let pg = page(for: vp, nearest: false), c.chip(at: convert(vp, to: pg), on: pg) != nil {
                NSCursor.openHand.set()
                return
            }
        }
        switch c.tool {
        case .pen, .occlusion, .question, .eraser, .problem:
            NSCursor.crosshair.set()
        case .highlight:
            NSCursor.iBeam.set()
        case .select:
            break
        }
    }
}
