import Foundation
import Testing
@testable import EngramCore

@Suite("Anki 옮기기 규칙")
struct AnkiConvertTests {
    @Test("HTML 을 글자로: 줄바꿈, 엔티티, 그림·소리 빼기")
    func plainText() {
        #expect(AnkiConvert.plainText("광합성<br>엽록체") == "광합성\n엽록체")
        #expect(AnkiConvert.plainText("<div>첫 줄</div><div>둘째 줄</div>") == "첫 줄\n둘째 줄")
        #expect(AnkiConvert.plainText("A &amp; B &lt;C&gt; &#44032; &#xAC00;&nbsp;끝") == "A & B <C> 가 가 끝")
        #expect(AnkiConvert.plainText("<b>굵게</b> <img src=\"a.png\"> [sound:a.mp3]말") == "굵게 말")
        #expect(AnkiConvert.plainText("<style>.x{}</style>본문") == "본문")
        #expect(AnkiConvert.hasMedia("<img src='x.jpg'>"))
        #expect(!AnkiConvert.hasMedia("그냥 글자"))
        #expect(AnkiConvert.html("a<b\n&") == "a&lt;b<br>&amp;")
    }

    @Test("카드 서식에 필드 채우기")
    func render() {
        let fields = ["Front": "앞", "Back": "뒤", "Extra": ""]
        #expect(AnkiConvert.render("{{Front}}", fields: fields) == "앞")
        #expect(AnkiConvert.plainText(AnkiConvert.render("{{FrontSide}}<hr id=answer>{{Back}}", fields: fields)) == "뒤")
        #expect(AnkiConvert.render("{{Back}}{{#Extra}}<br>{{Extra}}{{/Extra}}", fields: fields) == "뒤")
        #expect(AnkiConvert.render("{{^Extra}}없음{{/Extra}}", fields: fields) == "없음")
        #expect(AnkiConvert.render("{{text:Front}} {{type:Back}}", fields: fields) == "앞 ")
        #expect(AnkiConvert.render("{{Unknown}}", fields: fields) == "")
    }

    @Test("빈칸: 한 곳이면 빈칸 카드, 여러 곳이면 질문 카드")
    func cloze() {
        let text = "{{c1::광합성}}은 {{c2::엽록체::세포 기관}}에서 일어난다."
        #expect(AnkiConvert.clozes(in: text).map(\.number) == [1, 2])
        #expect(AnkiConvert.clozes(in: text)[1].hint == "세포 기관")
        #expect(AnkiConvert.clozeText(text, hiding: 2) == "광합성은 [세포 기관]에서 일어난다.")

        let one = AnkiConvert.convertCloze(text, number: 1)
        #expect(one == .init(kind: .cloze, prompt: "광합성은 엽록체에서 일어난다.", answer: "광합성"))

        let two = AnkiConvert.convertCloze("{{c1::A}}와 {{c1::B}}는 다르다", number: 1)
        #expect(two == .init(kind: .question, prompt: "[...]와 [...]는 다르다", answer: "A, B"))
        #expect(AnkiConvert.convertCloze(text, number: 3) == nil)
        #expect(AnkiConvert.convertCloze("<b>{{c1::굵은 답}}</b>이다", number: 1)?.answer == "굵은 답")
    }

    @Test("일정 옮기기: 복습 카드는 간격을 안정도로, 새 카드는 새 카드로")
    func schedule() {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let now = created.addingTimeInterval(100 * 86_400)
        let review = AnkiConvert.AnkiSchedule(type: 2, queue: 2, due: 103, interval: 20, factor: 2500, reps: 6, lapses: 1)
        let s = AnkiConvert.srs(review, created: created, now: now)
        #expect(s.phase == .review)
        #expect(s.due == created.addingTimeInterval(103 * 86_400))
        #expect(s.stability == 20)
        #expect(abs(s.difficulty - 5) < 0.001)
        #expect(s.reps == 6)
        #expect(s.lapses == 1)
        #expect(s.lastReview == s.due.addingTimeInterval(-20 * 86_400))

        let new = AnkiConvert.AnkiSchedule(type: 0, queue: 0, due: 5, interval: 0, factor: 0, reps: 0, lapses: 0)
        #expect(AnkiConvert.srs(new, created: created, now: now).phase == .new)
        #expect(AnkiConvert.AnkiSchedule(type: 2, queue: -1, due: 0, interval: 3, factor: 2500, reps: 1, lapses: 0).suspended)

        // 되돌려 옮기면 같은 날, 같은 간격
        let back = AnkiConvert.schedule(s, suspended: false, position: 0, created: created)
        #expect(back.type == 2)
        #expect(back.due == 103)
        #expect(back.interval == 20)
        #expect(back.factor == 2500)
        #expect(AnkiConvert.schedule(SRSState(), suspended: true, position: 7, created: created)
                == .init(type: 0, queue: -1, due: 7, interval: 0, factor: 0, reps: 0, lapses: 0))
        #expect(AnkiConvert.difficulty(factor: 1300) > AnkiConvert.difficulty(factor: 2500))
        #expect(AnkiConvert.factor(difficulty: AnkiConvert.difficulty(factor: 2100)) == 2100)
    }
}
