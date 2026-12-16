import AppKit
import PDFKit

/// 튜토리얼용 연습 PDF 를 코드로 만든다. 글자는 실제 텍스트라 칠하고 검색할 수 있다.
enum TutorialPDF {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Engram", isDirectory: true)
            .appendingPathComponent("Engram 튜토리얼.pdf")
    }

    // 글꼴
    private static let title = NSFont.systemFont(ofSize: 28, weight: .bold)
    private static let h2 = NSFont.systemFont(ofSize: 17, weight: .bold)
    private static let body = NSFont.systemFont(ofSize: 12.5)
    private static let small = NSFont.systemFont(ofSize: 10.5)
    private static let reading = NSFont(name: "AppleMyungjo", size: 15) ?? NSFont.systemFont(ofSize: 15)

    private static let ink = NSColor(white: 0.12, alpha: 1)
    private static let muted = NSColor(white: 0.45, alpha: 1)
    private static let accent = NSColor(srgbRed: 0.33, green: 0.24, blue: 0.75, alpha: 1)
    private static let yellow = NSColor(srgbRed: 0.93, green: 0.70, blue: 0.05, alpha: 1)
    private static let blue = NSColor(srgbRed: 0.16, green: 0.46, blue: 0.92, alpha: 1)

    @discardableResult
    static func write() -> URL? {
        let size = PDFComposer.a4
        guard let data = PDFComposer.make(size: size, pages: [page1, page2, page3, page4]) else { return nil }
        let target = url
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    private static func header(_ w: inout PageWriter, step: String) {
        w.text("Engram 튜토리얼   \(step)", font: small, color: accent, after: 6)
    }

    private static func footer(_ size: CGSize, _ n: Int) {
        let s = PageWriter.attributed("\(n) / 4     연습용 문서라 마음대로 칠하고 지워도 돼요", small, muted, align: .center)
        s.draw(in: CGRect(x: 60, y: 28, width: size.width - 120, height: 18))
    }

    // MARK: 1쪽 — 칠하기, 가리기

    private static func page1(_ size: CGSize) {
        var w = PageWriter(size: size)
        header(&w, step: "1. 칠하고 가리기")
        w.text("Engram 시작하기", font: title, after: 10)
        w.text("이 문서는 연습장이에요. 아래 순서대로 한 번씩 해 보면 화면 왼쪽 아래 안내 카드에 하나씩 체크가 돼요. 3분 정도면 끝나요.",
               font: body, color: muted, after: 26)

        w.text("① 형광펜으로 카드 만들기", font: h2, after: 6)
        w.text("H를 누르고 1번(핵심) 색으로 아래 노란 상자 안 문장을 드래그해서 칠해 보세요. 일부만 칠하면 그 부분만 빈칸이 돼요.",
               font: body, after: 12)
        w.box("기억은 다시 읽을 때보다 보지 않고 떠올리려고 애쓸 때 더 강해진다. 이렇게 배운 내용을 스스로 떠올려 보는 공부법을 인출 연습이라고 한다.",
              font: reading, stroke: yellow, fill: yellow.withAlphaComponent(0.06))

        w.text("2번(정의) 색은 용어에, 4번(모르겠음) 색은 이해가 안 되는 곳에 써요. 모르겠음으로 칠한 곳은 오른쪽 패널의 '헷갈린 곳'에 모여요.",
               font: body, after: 12)
        w.box("간격 효과란 같은 시간을 공부하더라도 한 번에 몰아서 하는 것보다 며칠에 나눠서 할 때 더 오래 기억되는 현상이다.",
              font: reading, stroke: blue, fill: blue.withAlphaComponent(0.05), after: 26)

        w.text("② 가리고 떠올리기", font: h2, after: 6)
        w.text("R을 누르면 칠한 곳이 전부 가려져요. 가려진 내용을 먼저 떠올려 보고, 가림막을 눌러서 맞았는지 확인하세요. 확인한 곳을 다시 누르면 다시 가려지고, ⇧R을 누르면 한꺼번에 가려져요. 가리기 모드에서 새로 칠한 곳은 바로 가려지고, R을 한 번 더 누르면 꺼져요.",
               font: body, after: 12)
        w.text("색 정리    1 핵심, 2 정의 (카드가 만들어짐)    3 예시    4 모르겠음 (헷갈린 곳에 모임)",
               font: small, color: muted)
        footer(size, 1)
    }

    // MARK: 2쪽 — 그림 가리기, 질문

    private static func page2(_ size: CGSize) {
        var w = PageWriter(size: size)
        header(&w, step: "2. 그림 가리기와 질문")
        w.text("③ 그림 가리기", font: h2, after: 6)
        w.text("O를 누르고 아래 그림에서 이름표 하나를 드래그해서 덮어 보세요. 수식이나 그래프, 표처럼 글로 옮기기 힘든 건 이렇게 카드로 만들면 돼요.",
               font: body, after: 22)

        // 기억의 세 단계 도식
        let boxW: CGFloat = 120, boxH: CGFloat = 54
        let top = w.top + 10
        let gap = (w.width - boxW * 3) / 2
        let labels = ["부호화", "저장", "인출"]
        let subs = ["받아들이기", "유지하기", "꺼내기"]
        var centers: [CGPoint] = []
        for i in 0..<3 {
            let r = w.rect(top: top, height: boxH, x: w.margin + CGFloat(i) * (boxW + gap), width: boxW)
            let path = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
            accent.withAlphaComponent(0.08).setFill()
            path.fill()
            accent.setStroke()
            path.lineWidth = 1.4
            path.stroke()
            PageWriter.attributed(labels[i], NSFont.systemFont(ofSize: 17, weight: .semibold), ink, align: .center)
                .draw(in: CGRect(x: r.minX, y: r.midY - 4, width: r.width, height: 24))
            PageWriter.attributed(subs[i], small, muted, align: .center)
                .draw(in: CGRect(x: r.minX, y: r.minY + 7, width: r.width, height: 16))
            centers.append(CGPoint(x: r.midX, y: r.midY))
        }
        // 화살표
        accent.setStroke()
        accent.setFill()
        for i in 0..<2 {
            let from = CGPoint(x: centers[i].x + boxW / 2 + 6, y: centers[i].y)
            let to = CGPoint(x: centers[i + 1].x - boxW / 2 - 6, y: centers[i + 1].y)
            arrow(from: from, to: to)
        }
        // 인출 → 저장 되먹임
        let back = NSBezierPath()
        let s = CGPoint(x: centers[2].x, y: centers[2].y - boxH / 2 - 4)
        let e = CGPoint(x: centers[1].x, y: centers[1].y - boxH / 2 - 4)
        back.move(to: s)
        back.curve(to: e, controlPoint1: CGPoint(x: s.x, y: s.y - 46), controlPoint2: CGPoint(x: e.x, y: e.y - 46))
        back.lineWidth = 1.4
        let dash: [CGFloat] = [4, 3]
        back.setLineDash(dash, count: 2, phase: 0)
        back.stroke()
        arrowHead(at: e, angle: .pi / 2)
        PageWriter.attributed("떠올릴수록 오래 남는다", small, accent, align: .center)
            .draw(in: CGRect(x: (s.x + e.x) / 2 - 90, y: s.y - 62, width: 180, height: 16))

        w.top = top + boxH + 90

        w.text("④ 질문 남기기", font: h2, after: 6)
        w.text("Q를 누르고 이 문단 옆 빈 곳을 클릭하세요. 궁금한 걸 질문으로 적고 내 답도 써 보세요. 답을 쓰면 카드가 되고, 비워 두면 메모로만 남아요. 만든 질문은 끌어서 옮길 수 있어요.",
               font: body, after: 12)
        w.box("질문 예시\n다시 읽는 것보다 떠올리는 게 왜 더 오래 남을까?\n잘 안 떠오를수록 오히려 효과가 큰 이유는 뭘까?",
              font: reading, stroke: NSColor.systemPurple, fill: NSColor.systemPurple.withAlphaComponent(0.05))
        footer(size, 2)
    }

    private static func arrow(from: CGPoint, to: CGPoint) {
        let p = NSBezierPath()
        p.move(to: from)
        p.line(to: to)
        p.lineWidth = 1.6
        p.stroke()
        arrowHead(at: to, angle: atan2(to.y - from.y, to.x - from.x))
    }

    private static func arrowHead(at tip: CGPoint, angle: CGFloat) {
        let len: CGFloat = 9, spread: CGFloat = 0.45
        let p = NSBezierPath()
        p.move(to: tip)
        p.line(to: CGPoint(x: tip.x - len * cos(angle - spread), y: tip.y - len * sin(angle - spread)))
        p.line(to: CGPoint(x: tip.x - len * cos(angle + spread), y: tip.y - len * sin(angle + spread)))
        p.close()
        p.fill()
    }

    // MARK: 3쪽 — 펜, 요약, 복습

    private static func page3(_ size: CGSize) {
        var w = PageWriter(size: size)
        header(&w, step: "3. 필기와 정리")
        w.text("⑤ 펜으로 쓰기", font: h2, after: 6)
        w.text("P를 누르면 펜이에요. 색, 굵기, 마커는 위쪽 팔레트에서 고르거나 펜 상태에서 1~6(색), [ ](굵기), M(마커) 키로 바꿀 수 있어요. 태블릿 펜은 선택 도구일 때도 바로 써지고, 펜 뒤쪽으로 문지르면 지워져요. 빈 페이지가 필요하면 더 보기(…) 메뉴의 '필기 페이지 넣기'에서 추가하세요.",
               font: body, after: 12)

        let area = w.rect(top: w.top, height: 250)
        NotePaper.draw(.grid, in: area)
        let frame = NSBezierPath(roundedRect: area, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.70, green: 0.75, blue: 0.84, alpha: 1).setStroke()
        frame.lineWidth = 1
        frame.stroke()
        PageWriter.attributed("여기에 아무거나 써 보세요", small, muted)
            .draw(in: CGRect(x: area.minX + 10, y: area.maxY - 20, width: area.width - 20, height: 16))
        w.top += 250 + 26

        w.text("⑥ 내 말로 한 줄", font: h2, after: 6)
        w.text("오른쪽 패널(⌥⌘I)의 '내 말로 한 줄' 칸에 이 튜토리얼에서 배운 걸 한 문장으로 써 보세요. 문서는 보지 말고 기억나는 대로 쓰면 돼요.",
               font: body, after: 22)

        w.text("⑦ 복습해 보기", font: h2, after: 6)
        w.text("⌘⇧R로 복습을 시작하세요. 앞면을 보고 답을 먼저 떠올린 다음 스페이스를 누르고, 얼마나 잘 기억났는지 1~4로 고르면 돼요. 고른 결과에 맞춰 다음 복습 날짜가 정해져요.",
               font: body)
        footer(size, 3)
    }

    // MARK: 4쪽 — 단축키

    private static func page4(_ size: CGSize) {
        var w = PageWriter(size: size)
        header(&w, step: "한눈에 보기")
        w.text("단축키", font: title, after: 18)

        let rows: [(String, String)] = [
            ("V", "선택, 스크롤"),
            ("H", "형광펜 (1 핵심, 2 정의, 3 예시, 4 모르겠음)"),
            ("P", "펜 (1~6 색, [ ] 굵기, M 마커)"),
            ("E", "지우개 (실수했으면 ⌘Z)"),
            ("O", "가리개 (드래그해서 그림 카드 만들기)"),
            ("Q", "질문, 메모"),
            ("R", "가리기 모드 켜기/끄기"),
            ("Esc", "선택 도구로"),
            ("⌥⌘I", "정리 패널"),
            ("⌘⇧R", "복습 시작"),
            ("Space, 1~4", "복습할 때 답 확인, 평가"),
            ("⌘K", "명령 팔레트 (명령, 문서, 카드 검색)"),
        ]
        for (key, desc) in rows {
            let rowTop = w.top
            let keyRect = w.rect(top: rowTop, height: 24, width: 96)
            let pill = NSBezierPath(roundedRect: keyRect, xRadius: 6, yRadius: 6)
            NSColor(white: 0.94, alpha: 1).setFill()
            pill.fill()
            PageWriter.attributed(key, NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), ink, align: .center)
                .draw(in: keyRect.insetBy(dx: 4, dy: 4))
            PageWriter.attributed(desc, body, ink)
                .draw(in: w.rect(top: rowTop + 4, height: 20, x: w.margin + 112, width: w.width - 112))
            w.space(34)
        }

        w.space(16)
        w.text("PDF 말고도 사진, Word, PPT, 한글, 마크다운, 전자책을 열 수 있어요. 사진은 글자를 인식해 둬서 형광펜도 돼요.",
               font: body, color: muted, after: 6)
        w.text("튜토리얼은 도움말 메뉴에서 언제든 다시 할 수 있어요.",
               font: body, color: muted)
        footer(size, 4)
    }
}
