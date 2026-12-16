import Foundation
import Testing
@testable import EngramCore

@Suite("프로필과 추천 설정")
struct ProfileTests {
    @Test("하루 시간에 맞춘 새 카드 수: 새 카드 30초 + 쌓이는 복습 7장 × 15초")
    func newPerDay() {
        #expect(ProfileRecommendation.newPerDay(minutes: 10) == 5, "아무리 짧아도 5장")
        #expect(ProfileRecommendation.newPerDay(minutes: 20) == 9)
        #expect(ProfileRecommendation.newPerDay(minutes: 30) == 13)
        #expect(ProfileRecommendation.newPerDay(minutes: 60) == 27)
        #expect(ProfileRecommendation.newPerDay(minutes: 90) == 40)
        #expect(ProfileRecommendation.newPerDay(minutes: 240) == 40, "많아도 40장")
        let choices = StudyProfile.minuteChoices.map(ProfileRecommendation.newPerDay)
        #expect(choices == choices.sorted(), "시간이 늘면 줄지 않는다")
    }

    @Test("간격 복습이 처음이면 평가 버튼 두 개")
    func buttons() {
        for e in StudyProfile.Experience.allCases {
            let rec = ProfileRecommendation(StudyProfile(stage: .highGeneral, grade: 2, experience: e))
            #expect(rec.twoButtons == (e == .beginner))
        }
    }

    @Test("목표 기본값은 지금 나와 학년에서")
    func defaultGoals() {
        #expect(StudyProfile(stage: .middle, grade: 2).goals == [.schoolExam])
        #expect(StudyProfile(stage: .highGeneral, grade: 1).goals == [.schoolExam])
        #expect(StudyProfile(stage: .highGeneral, grade: 3).goals == [.schoolExam, .suneung])
        #expect(StudyProfile(stage: .highVocational, grade: 2).goals == [.schoolExam, .certificate])
        #expect(StudyProfile(stage: .university, grade: 1).goals == [.major])
        #expect(StudyProfile(stage: .retake).goals == [.suneung])
        #expect(StudyProfile(stage: .adult).goals == [.certificate])
        #expect(StudyProfile(stage: .adult, goals: [.language]).goals == [.language], "고른 게 있으면 그대로")
    }

    @Test("맞지 않는 값은 고쳐서 받는다")
    func clamps() {
        #expect(StudyProfile(stage: .highGeneral, grade: 7).grade == 3)
        #expect(StudyProfile(stage: .university, grade: 4).grade == 4)
        #expect(StudyProfile(stage: .adult, grade: 2).grade == nil, "학년이 없는 단계")
        #expect(StudyProfile(stage: .highGeneral, field: .machine).field == nil, "전공 분야는 직업계고만")
        #expect(StudyProfile(stage: .highVocational, field: .machine).field == .machine)
        #expect(StudyProfile(stage: .adult, minutesPerDay: 0).minutesPerDay == 5)
    }

    @Test("저장했다 읽어도 같고, 요약 문장이 읽힌다")
    func codableAndSummary() throws {
        let p = StudyProfile(stage: .highVocational, grade: 2, field: .electric, experience: .tried,
                             minutesPerDay: 45, createdAt: t0)
        let back = try JSONDecoder().decode(StudyProfile.self, from: JSONEncoder().encode(p))
        #expect(back == p)
        #expect(p.summary == "고등학생 (특성화고·마이스터고) 2학년 · 전기 · 내신·자격증 · 하루 45분")
    }
}
