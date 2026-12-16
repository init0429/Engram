import Foundation
import Testing
@testable import EngramCore

@Suite("과목별 복습")
struct SubjectTests {
    @Test("과목별 복습을 끄면(과목 없음) 모든 문서 카드가 한 흐름으로 섞인다")
    func offMeansOneDefaultFlow() {
        let math = UUID(), korean = UUID()
        let cards = (0..<4).map { makeCard(doc: $0 % 2 == 0 ? math : korean) }
        var rng = SeededRandom(seed: 9)
        let out = ReviewQueue.build(cards, subject: { _ in nil }, order: .document,
                                    rank: [math: 0, korean: 1], using: &rng)
        // 문서 순서대로 한 묶음: 수학 문서 카드 둘, 그다음 국어 문서 카드 둘
        #expect(out.map(\.docID) == [math, math, korean, korean])
    }

    @Test("과목마다 복습 방식")
    func styles() {
        let question = makeCard(kind: .question, answer: "x = 2")
        let cloze = makeCard(kind: .cloze)
        #expect(StudySubject.math.style(for: question).plan)
        #expect(StudySubject.math.style(for: question).attempt)
        #expect(!StudySubject.math.style(for: cloze).plan)
        #expect(StudySubject.science.style(for: cloze).confidence)
        #expect(StudySubject.language.style(for: question).input == .line)
        #expect(StudySubject.korean.style(for: cloze) == ReviewStyle())
        var code = makeCard(kind: .question)
        code.answer = "func f() {\n    return 1\n}"
        #expect(StudySubject.computing.style(for: code).input == .parsons)
    }

    @Test("과목 7개, 저장 이름은 그대로")
    func subjectsAreStable() {
        #expect(StudySubject.allCases.map(\.rawValue) ==
                ["math", "science", "korean", "language", "social", "computing", "medicine"])
        for s in StudySubject.allCases {
            #expect(!s.steps.isEmpty)
            #expect(!s.evidence.isEmpty)
        }
    }

    @Test("줄 맞추기용 코드 줄: 빈 줄 빼고 들여쓰기는 남긴다")
    func codeLines() {
        #expect(StudySubject.codeLines("a\n\n    b  \n\tc") == ["a", "    b", "\tc"])
    }
}
