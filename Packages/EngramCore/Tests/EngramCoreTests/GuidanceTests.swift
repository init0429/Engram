import Testing
@testable import EngramCore

@Suite("안내 줄여 가기")
struct GuidanceTests {
    @Test("처음이면 자세히, 복습이 쌓이면 줄인다")
    func beginner() {
        #expect(Guidance.level(experience: .beginner, reviews: 0) == .full)
        #expect(Guidance.level(experience: .beginner, reviews: 299) == .full)
        #expect(Guidance.level(experience: .beginner, reviews: 300) == .light)
        #expect(Guidance.level(experience: .beginner, reviews: 1499) == .light)
        #expect(Guidance.level(experience: .beginner, reviews: 1500) == .minimal)
        #expect(Guidance.level(experience: nil, reviews: 0) == .full, "프로필이 없으면 처음으로 본다")
    }

    @Test("써 본 사람은 더 일찍 줄인다")
    func experienced() {
        #expect(Guidance.level(experience: .tried, reviews: 0) == .light)
        #expect(Guidance.level(experience: .regular, reviews: 0) == .light)
        #expect(Guidance.level(experience: .regular, reviews: 700) == .minimal)
        for n in [0, 100, 500, 2000] {
            #expect(Guidance.level(experience: .beginner, reviews: n) <= Guidance.level(experience: .tried, reviews: n))
            #expect(Guidance.level(experience: .tried, reviews: n) <= Guidance.level(experience: .regular, reviews: n))
        }
    }

    @Test("단축키 안내는 이 앱 복습 수로만, 단계 표시와 코치는 마지막에 뺀다")
    func hints() {
        #expect(Guidance.showsKeyHints(reviews: 0, level: .light), "써 본 사람도 이 앱 단축키는 처음")
        #expect(!Guidance.showsKeyHints(reviews: 100, level: .light))
        #expect(Guidance.showsKeyHints(reviews: 5000, level: .full), "늘 자세히")
        #expect(Guidance.showsStageTrail(.light))
        #expect(!Guidance.showsStageTrail(.minimal))
        #expect(Guidance.showsStrategyCoach(.full))
        #expect(!Guidance.showsStrategyCoach(.minimal))
    }
}
