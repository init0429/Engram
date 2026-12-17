#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import EngramCore

@Suite("문제 카드·서술형·순서")
struct ProblemTests {
    let doc = UUID()

    func problem(_ topic: String? = nil, doc: UUID? = nil) -> Card {
        var c = makeCard(doc: doc ?? self.doc, kind: .occlusion)
        c.rect = CGRect(x: 10, y: 10, width: 200, height: 120)
        c.problem = ProblemSpec(answerKind: .choice, choices: [3], topic: topic)
        return c
    }

    @Test("객관식은 정답을 모두 골라야 맞고, 단답은 띄어쓰기·대소문자·동그라미 숫자를 무시한다")
    func grading() {
        let one = ProblemSpec(answerKind: .choice, choices: [3])
        #expect(one.grade(chosen: [3], typed: "") == true)
        #expect(one.grade(chosen: [2], typed: "") == false)
        #expect(one.grade(chosen: [], typed: "") == false)
        let two = ProblemSpec(answerKind: .choice, choices: [1, 4])
        #expect(two.grade(chosen: [1], typed: "") == false)
        #expect(two.grade(chosen: [4, 1], typed: "") == true)
        #expect(two.answerText == "①, ④")

        let short = ProblemSpec(answerKind: .short, accepted: ["Mitochondria", "미토콘드리아"])
        #expect(short.grade(chosen: [], typed: " mito chondria ") == true)
        #expect(short.grade(chosen: [], typed: "미토 콘드리아.") == true)
        #expect(short.grade(chosen: [], typed: "엽록체") == false)
        #expect(short.grade(chosen: [], typed: "  ") == false)
        let number = ProblemSpec(answerKind: .short, accepted: ["12"])
        #expect(number.grade(chosen: [], typed: "１２") == true)
        #expect(ShortAnswer.normalize("③") == "3")

        #expect(ProblemSpec(answerKind: .selfCheck).grade(chosen: [1], typed: "x") == nil)
        #expect(ProblemSpec.circled(1) == "①")
        #expect(ProblemSpec.circled(25) == "25")
        #expect(ProblemSpec(answerKind: .choice, optionCount: 40).options == 10)
    }

    @Test("서술형: 띄어쓰기와 조사가 달라도 요소를 찾고, / 로 적은 다른 표현도 인정한다")
    func rubric() {
        let elements = ["엽록체", "빛 에너지를 화학 에너지로", "포도당/녹말", "이산화 탄소"]
        let answer = "광합성은 엽록체에서 일어나고 빛에너지가 화학에너지로 바뀌어 녹말이 만들어진다."
        #expect(Rubric.matches(answer: answer, elements: elements) == [true, true, true, false])
        #expect(Rubric.suggestedRating(matched: 3, total: 4) == .hard)
        #expect(Rubric.suggestedRating(matched: 4, total: 4) == .good)
        #expect(Rubric.suggestedRating(matched: 2, total: 4) == .again)
        #expect(Rubric.matches(answer: "", elements: ["엽록체"]) == [false])
        // 조사를 떼다 낱말이 너무 짧아지면 그대로 둔다 ("이" 를 떼면 한 글자)
        #expect(Rubric.stem("눈이") == "눈이")
        #expect(Rubric.stem("세포막은") == "세포막")
        #expect(Rubric.stem("Cell") == "cell")
    }

    @Test("순서 카드: 번호를 떼어 단계로 읽고, 제자리인 단계를 센다")
    func sequence() {
        let steps = SequenceCheck.steps(from: "1. 보호구 착용\n2) 용기 밸브 열기\n\n③ 토치 점화\n불꽃 조절")
        #expect(steps == ["보호구 착용", "용기 밸브 열기", "토치 점화", "불꽃 조절"])
        // 숫자로 시작하는 단계 내용은 그대로 둔다
        #expect(SequenceCheck.steps(from: "2026년 계획\n3D 출력") == ["2026년 계획", "3D 출력"])
        let swapped = [steps[1], steps[0], steps[2], steps[3]]
        #expect(SequenceCheck.inPlace(swapped, solution: steps) == 2)
        #expect(SequenceCheck.suggestedRating(swapped, solution: steps) == .again)
        #expect(SequenceCheck.suggestedRating(steps, solution: steps) == .good)
    }

    @Test("틀린 문제 모음: 두 번 이상 틀린 문제만, 먼저 떠올리기와 다른 카드는 빼고")
    func repeatedMisses() {
        let a = problem("함수"), b = problem("확률"), plain = makeCard(doc: doc)
        func miss(_ c: Card, _ t: Double, kind: ReviewKind = .review, reason: MistakeReason? = nil) -> ReviewEvent {
            ReviewEvent(cardID: c.id, docID: c.docID, date: t0 + t, rating: 1, seconds: 30, kind: kind, mistake: reason)
        }
        let log = [
            miss(a, 1, reason: .calculation), miss(a, 2, kind: .cram, reason: .calculation), miss(a, 3, reason: .concept),
            miss(b, 1, reason: .reading), miss(b, 2, kind: .pretest),
            miss(plain, 1), miss(plain, 2), miss(plain, 3),
        ]
        let counts = ProblemReview.missCounts(cards: [a, b, plain], log: log)
        #expect(counts[a.id] == 3)
        #expect(counts[b.id] == 1)
        #expect(counts[plain.id] == nil)
        #expect(ProblemReview.repeatedMisses(cards: [a, b, plain], log: log).map(\.id) == [a.id])
        let reasons = ProblemReview.reasonCounts(log, cardIDs: [a.id])
        #expect(reasons[.calculation] == 2)
        #expect(reasons[.concept] == 1)
        #expect(reasons[.reading] == nil)
    }

    @Test("섞어 내기: 할 수 있으면 같은 유형이 연달아 나오지 않고, 하나도 빠지지 않는다")
    func interleave() {
        let items = Array(repeating: "A", count: 4) + Array(repeating: "B", count: 3) + ["C", "C"]
        for seed in 0..<20 {
            var rng = SeededRandom(seed: UInt64(seed))
            let out = Interleave.order(items, key: { $0 }, using: &rng)
            #expect(out.sorted() == items.sorted())
            #expect(Interleave.adjacentRepeats(out, key: { $0 }) == 0)
        }
        // 한 유형이 너무 많으면 붙을 수밖에 없는 만큼만 붙는다
        var rng = SeededRandom(seed: 7)
        let lopsided = Interleave.order(["A", "A", "A", "A", "B"], key: { $0 }, using: &rng)
        #expect(Interleave.adjacentRepeats(lopsided, key: { $0 }) == 2)
    }

    @Test("복습 순서: 섞어 내는 묶음에서 문제 카드끼리 같은 유형이 연달아 나오지 않고, 다른 카드 자리는 그대로")
    func queueSpreadsProblems() {
        let problems = (0..<4).map { _ in problem("함수") } + (0..<3).map { _ in problem("확률") } + [problem("수열")]
        let plain = (0..<5).map { _ in makeCard(doc: doc) }
        for seed in 0..<10 {
            var rng = SeededRandom(seed: UInt64(seed))
            let out = ReviewQueue.build(problems + plain, subject: { _ in nil }, order: .shuffled, rank: [:], using: &rng)
            #expect(out.count == problems.count + plain.count)
            let onlyProblems = out.filter { $0.problem != nil }
            #expect(Interleave.adjacentRepeats(onlyProblems, key: ProblemReview.topicKey) == 0)
        }
        // 자리 바꾸기는 문제 카드 자리 안에서만
        var rng = SeededRandom(seed: 3)
        let mixed = [plain[0], problems[0], problems[1], plain[1], problems[2], problems[4]]
        let spread = Interleave.problemsSpread(mixed, using: &rng)
        #expect(spread[0].id == plain[0].id)
        #expect(spread[3].id == plain[1].id)
        #expect(Set(spread.map(\.id)) == Set(mixed.map(\.id)))
        // 유형이 없으면 문서로 가린다
        #expect(ProblemReview.topicKey(problem(nil)) == "d:" + doc.uuidString)
        #expect(ProblemReview.topicKey(problem(" 이차 함수 ")) == ProblemReview.topicKey(problem("이차함수")))
    }

    @Test("새 필드는 저장했다 읽어도 같고, 모르는 카드 종류는 질문 카드로 읽는다")
    func persistence() throws {
        var c = problem("함수")
        c.problem?.solutionPage = 3
        c.problem?.solutionRect = CGRect(x: 1, y: 2, width: 3, height: 4)
        var essay = makeCard(doc: doc, kind: .question)
        essay.rubric = ["엽록체", "빛"]
        var seq = makeCard(doc: doc, kind: .question)
        seq.steps = ["가", "나", "다"]
        let data = try JSONEncoder().encode([c, essay, seq])
        let back = try JSONDecoder().decode([Card].self, from: data)
        #expect(back == [c, essay, seq])
        #expect(back.map(\.variant) == [.problem, .essay, .sequence])
        #expect(makeCard(doc: doc).variant == .cloze)

        // 새 필드가 없는 예전 카드 JSON 에는 새 키가 생기지 않는다 (예전 앱과 같은 모양)
        let plainJSON = String(decoding: try JSONEncoder().encode(makeCard(doc: doc)), as: UTF8.self)
        #expect(!plainJSON.contains("problem") && !plainJSON.contains("rubric") && !plainJSON.contains("steps"))

        // 앞으로 생길 종류
        let future = plainJSON.replacingOccurrences(of: "\"kind\":\"cloze\"", with: "\"kind\":\"drawing\"")
        let decoded = try JSONDecoder().decode(Card.self, from: Data(future.utf8))
        #expect(decoded.kind == .question)
    }

    @Test("틀린 이유는 기록 배열 여섯째 값으로 남고, 확신도가 없어도 자리를 지킨다")
    func mistakeInHistory() throws {
        let card = problem()
        let events = [
            ReviewEvent(cardID: card.id, docID: doc, date: t0, rating: 1, seconds: 42.3, kind: .review, mistake: .time),
            ReviewEvent(cardID: card.id, docID: doc, date: t0 + 60, rating: 1, seconds: 3, kind: .cram,
                        confidence: .sure, mistake: .concept),
            ReviewEvent(cardID: card.id, docID: doc, date: t0 + 120, rating: 3, seconds: 3, kind: .review),
        ]
        let data = try JSONEncoder().encode(ReviewHistory(events: events))
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains(",0,null,4]"))
        let back = try JSONDecoder().decode(ReviewHistory.self, from: data).events
        #expect(back.map(\.mistake) == [.time, .concept, nil])
        #expect(back[1].confidence == .sure)
    }
}
