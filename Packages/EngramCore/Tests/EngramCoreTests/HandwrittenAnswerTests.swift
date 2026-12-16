import Foundation
import Testing
@testable import EngramCore

@Suite("손글씨 답 견주기")
struct HandwrittenAnswerTests {
    @Test("같은 답: 띄어쓰기·대소문자·조사를 덧붙인 것")
    func match() {
        #expect(HandwrittenAnswer.check(candidates: ["광합성"], answer: "광합성").verdict == .match)
        #expect(HandwrittenAnswer.check(candidates: ["빛 에너지"], answer: "빛에너지").verdict == .match)
        #expect(HandwrittenAnswer.check(candidates: ["Mitochondria"], answer: "mitochondria").verdict == .match)
        #expect(HandwrittenAnswer.check(candidates: ["엽록체에서"], answer: "엽록체").verdict == .match)
        #expect(HandwrittenAnswer.check(candidates: ["③"], answer: "3").verdict == .match)
        // 다른 표현 중 하나
        #expect(HandwrittenAnswer.check(candidates: ["탄소 동화"], answer: "광합성/탄소 동화").verdict == .match)
    }

    @Test("한두 글자 다르면 거의 같음, 짧은 답은 봐주지 않음")
    func close() {
        let r = HandwrittenAnswer.check(candidates: ["광합섬"], answer: "광합성")
        #expect(r.verdict == .close)
        #expect(r.read == "광합섬")
        #expect(HandwrittenAnswer.check(candidates: ["mitocondria"], answer: "mitochondria").verdict == .close)
        #expect(HandwrittenAnswer.check(candidates: ["답은 광합섬 이다"], answer: "광합성").verdict == .close)
        #expect(HandwrittenAnswer.check(candidates: ["2"], answer: "3").verdict == .different)
        #expect(HandwrittenAnswer.check(candidates: ["12"], answer: "2").verdict == .different)
        #expect(HandwrittenAnswer.check(candidates: ["세포막"], answer: "광합성").verdict == .different)
    }

    @Test("여러 후보 중 가장 가까운 것, 못 읽었을 때")
    func candidates() {
        let r = HandwrittenAnswer.check(candidates: ["광힙섬", "광합성", "강합성"], answer: "광합성")
        #expect(r == .init(verdict: .match, read: "광합성"))
        #expect(HandwrittenAnswer.check(candidates: [], answer: "광합성").verdict == .unreadable)
        #expect(HandwrittenAnswer.check(candidates: ["  ", "…"], answer: "광합성").verdict == .unreadable)
        #expect(HandwrittenAnswer.check(candidates: ["무엇"], answer: "").verdict == .different)
    }

    @Test("권하는 평가와 편집 거리")
    func rating() {
        #expect(HandwrittenAnswer.suggestedRating(.match) == .good)
        #expect(HandwrittenAnswer.suggestedRating(.different) == .again)
        #expect(HandwrittenAnswer.suggestedRating(.close) == nil)
        #expect(HandwrittenAnswer.suggestedRating(.unreadable) == nil)
        #expect(HandwrittenAnswer.distance("kitten", "sitting") == 3)
        #expect(HandwrittenAnswer.distance("", "abc") == 3)
        #expect(HandwrittenAnswer.distance("광합성", "광합성") == 0)
        #expect(HandwrittenAnswer.allowance(for: 2) == 0)
        #expect(HandwrittenAnswer.allowance(for: 4) == 1)
        #expect(HandwrittenAnswer.allowance(for: 12) == 2)
    }
}
