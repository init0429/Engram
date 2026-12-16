import Foundation
import Testing
@testable import EngramCore

@Suite("AI 도우미: 후보 검증·쪽 나누기·비용·답 비교")
struct AssistantTests {
    let pages = [
        TermSuggester.PageText(page: 0, text: "광합성은 빛 에너지를 이용해\n포도당을 만드는 과정이다. 엽록체에서 일어난다."),
        TermSuggester.PageText(page: 1, text: "세포 호흡은 포도당을 분해해 에너지를 얻는 과정이다."),
    ]

    @Test("후보는 보낸 쪽 원문에 있는 문장만 근거로 남는다")
    func citationsRequired() {
        let wire: [AssistantWire.Candidate] = [
            // 줄바꿈·띄어쓰기가 달라도 원문에 있으면 남는다
            .init(type: "cloze", page: 1, quote: "광합성은 빛 에너지를 이용해 포도당을 만드는 과정이다.", term: "빛 에너지"),
            // 원문에 없는 문장 (지어낸 근거)
            .init(type: "cloze", page: 1, quote: "광합성은 밤에만 일어난다.", term: "밤"),
            // 보내지 않은 쪽
            .init(type: "cloze", page: 7, quote: "세포 호흡은 포도당을 분해해 에너지를 얻는 과정이다.", term: "포도당"),
            // 빈칸 말이 근거 문장 안에 없다
            .init(type: "cloze", page: 2, quote: "세포 호흡은 포도당을 분해해 에너지를 얻는 과정이다.", term: "미토콘드리아"),
            // 응용 질문: 질문·답·근거가 다 있다
            .init(type: "question", page: 2, quote: "세포 호흡은 포도당을 분해해 에너지를 얻는 과정이다.",
                  question: "광합성과 세포 호흡에서 포도당의 역할은 어떻게 다른가?", answer: "광합성은 만들고 세포 호흡은 분해한다."),
            // 답이 빈 질문
            .init(type: "question", page: 2, quote: "세포 호흡은 포도당을 분해해 에너지를 얻는 과정이다.", question: "왜 그럴까?"),
            // 모르는 종류
            .init(type: "essay", page: 1, quote: "엽록체에서 일어난다.", term: "엽록체"),
        ]
        let found = AssistantCheck.validate(wire, pages: pages, source: .claude)
        #expect(found.count == 2)
        #expect(found.allSatisfy { c in pages.contains { $0.page == c.page } && !c.quote.isEmpty })
        #expect(found[0].kind == .cloze && found[0].page == 0 && found[0].term == "빛 에너지")
        #expect(found[1].kind == .question && found[1].page == 1)
        #expect(found.allSatisfy { $0.source == .claude })
    }

    @Test("이미 카드로 만든 말과 같은 후보 되풀이는 뺀다")
    func existingAndDuplicates() {
        let q = "광합성은 빛 에너지를 이용해 포도당을 만드는 과정이다."
        let wire: [AssistantWire.Candidate] = [
            .init(type: "cloze", page: 1, quote: q, term: "포도당"),
            .init(type: "cloze", page: 1, quote: q, term: "빛 에너지"),
            .init(type: "cloze", page: 1, quote: q, term: "빛에너지"),
        ]
        let found = AssistantCheck.validate(wire, pages: pages, existing: ["포도당"], source: .onDevice)
        #expect(found.map(\.term) == ["빛 에너지"])
        // 빈칸 후보는 기존 카드 후보 모양으로 바꿔 형광펜 찾기를 그대로 쓴다
        let suggestion = try? #require(found.first?.suggestion)
        #expect(suggestion?.kind == .assistant)
        #expect(suggestion?.sentence == q)
    }

    @Test("쪽 나누기: 한도를 넘지 않고, 긴 쪽은 문장 끝에서 나누며 쪽 번호를 지킨다")
    func chunking() {
        let sentence = "가나다라마바사아자차카타파하 문장이다. "
        let long = TermSuggester.PageText(page: 3, text: String(repeating: sentence, count: 40))
        let short = TermSuggester.PageText(page: 4, text: "짧은 쪽이다.")
        let chunks = AssistantChunker.chunks([long, short], maxCharacters: 200)
        #expect(chunks.count > 3)
        for chunk in chunks {
            #expect(chunk.reduce(0) { $0 + $1.text.count } <= 200)
        }
        let flat = chunks.flatMap { $0 }
        #expect(flat.filter { $0.page == 3 }.allSatisfy { $0.text.hasSuffix("다.") })
        #expect(flat.last?.page == 4)
        // 빈 쪽은 보내지 않는다
        #expect(AssistantChunker.chunks([TermSuggester.PageText(page: 0, text: " \n ")], maxCharacters: 100).isEmpty)
    }

    @Test("비용 어림: 한글은 한 글자에 1토큰쯤, 모델 값에 비례")
    func cost() {
        #expect(AssistantCost.tokens("가나다라") == 4)
        #expect(AssistantCost.tokens("abcdefgh") == 2)
        let doc = (0..<30).map { TermSuggester.PageText(page: $0, text: String(repeating: "광합성 과정 ", count: 150)) }
        let opus = AssistantCost.estimate(doc, model: .opus)
        let haiku = AssistantCost.estimate(doc, model: .haiku)
        #expect(opus.calls == haiku.calls && opus.calls >= 1)
        #expect(opus.dollars > haiku.dollars * 30)
        #expect(opus.dollars > 0.05 && opus.dollars < 2)
        #expect(AssistantCost.label(0.004) == "$0.01 미만")
        #expect(AssistantCost.label(0.256) == "$0.26")
        #expect(AssistantModel(id: "모르는 모델") == .opus)
        let used = AssistantUsage(inputTokens: 1_000_000, outputTokens: 0) + AssistantUsage(outputTokens: 1_000_000)
        #expect(used.dollars(.sonnet) == 12)
    }

    @Test("규칙 답 비교: 정답 요소마다 들어갔는지 본다")
    func ruleReview() {
        let review = RuleReview.review(answer: "빛 에너지를 화학 에너지로 바꾼다, 엽록체에서 일어난다",
                                       attempt: "엽록체에서 빛을 받아서 일어나요")
        #expect(review.covered == ["엽록체에서 일어난다"])
        #expect(review.missing == ["빛 에너지를 화학 에너지로 바꾼다"])
        #expect(!review.tip.isEmpty)
        let full = RuleReview.review(answer: "엽록체", attempt: "엽록체요")
        #expect(full.missing.isEmpty && full.covered == ["엽록체"] && full.tip.isEmpty)
        #expect(RuleReview.elements("① 첫째\n② 둘째. 셋째") == ["첫째", "둘째", "셋째"])
    }

    @Test("지시문: 쪽 번호는 1부터, 이미 만든 카드 목록을 붙인다")
    func prompt() {
        let text = AssistantPrompt.suggestPrompt(pages, existing: ["엽록체"])
        #expect(text.contains("<page number=\"1\">"))
        #expect(text.contains("<page number=\"2\">"))
        #expect(text.contains("<existing_cards>\n엽록체"))
        let decoded = try? JSONDecoder().decode(AnswerReview.self, from: Data(#"{"missing": ["  a ", "a", ""]}"#.utf8))
        #expect(decoded?.tidied() == AnswerReview(missing: ["a"]))
    }
}
