import Foundation
import Testing
@testable import EngramCore

@Suite("학습 과정 프리셋")
struct PresetTests {
    func ids(_ p: StudyProfile) -> [String] { StudyPreset.recommended(for: p).map(\.id) }

    @Test("프로필에 맞는 과정")
    func recommended() {
        #expect(ids(StudyProfile(stage: .middle, grade: 2)) == ["middle"])
        #expect(ids(StudyProfile(stage: .highGeneral, grade: 1)) == ["high-common"])
        #expect(ids(StudyProfile(stage: .highGeneral, grade: 2)) == ["high-elective"])
        #expect(ids(StudyProfile(stage: .highGeneral, grade: 3)) == ["high-elective", "suneung-2028"])
        #expect(ids(StudyProfile(stage: .highVocational, grade: 1, field: .electric)) == ["high-common", "vocational-electric"])
        #expect(ids(StudyProfile(stage: .highVocational, grade: 2, field: .semiconductor)) == ["vocational-school", "certificate"],
                "자격증을 정해 두지 않은 분야는 일반 자격증 과정")
        #expect(ids(StudyProfile(stage: .university, grade: 2)) == ["university"])
        #expect(ids(StudyProfile(stage: .retake)) == ["suneung-2028"])
        #expect(ids(StudyProfile(stage: .adult, goals: [.certificate, .language])) == ["certificate", "language"])
        #expect(ids(StudyProfile(stage: .middle, goals: [])).isEmpty)
    }

    @Test("고른 폴더만, 이미 있는 이름은 빼고 만든다")
    func foldersToCreate() {
        let presets = [StudyPreset.highCommon, StudyPreset.suneung2028]
        let chosen: Set<String> = ["공통수학", "한국사", "수능 수학", "없는 폴더"]
        let out = StudyPreset.foldersToCreate(from: presets, chosen: chosen, existing: ["한 국 사"])
        #expect(out.map(\.name) == ["공통수학", "수능 수학"])
        #expect(out.map(\.subject) == [.math, .math])
    }

    @Test("과정 안 폴더 이름은 겹치지 않고, 직업계고 자격증은 필기·실기로 나뉜다")
    func catalogShape() throws {
        var all = [StudyPreset.middleSchool, .highCommon, .highElective, .suneung2028, .university, .language,
                   .certificate, .vocationalSchool]
        for field in VocationalField.allCases {
            if let p = StudyPreset.vocationalCertificates(field) { all.append(p) }
        }
        for p in all {
            #expect(Set(p.folders.map(\.name)).count == p.folders.count, "\(p.id)")
            #expect(!p.folders.isEmpty)
            #expect(p.folders.contains { $0.defaultOn }, "\(p.id): 하나는 골라 둔다")
        }
        let electric = try #require(StudyPreset.vocationalCertificates(.electric))
        #expect(electric.folders.map(\.name) == ["전기기능사 필기", "전기기능사 실기"])
        #expect(electric.folders.map(\.shortName) == ["필기", "실기"])
        let machine = try #require(StudyPreset.vocationalCertificates(.machine))
        #expect(machine.rows.map(\.group) == ["컴퓨터응용선반기능사", "컴퓨터응용밀링기능사", "전산응용기계제도기능사", "용접기능사"])
        #expect(machine.rows.allSatisfy { $0.folders.count == 2 })
        #expect(StudyPreset.highCommon.rows.count == 1, "묶음이 없으면 한 줄")
        let software = try #require(StudyPreset.vocationalCertificates(.software))
        #expect(software.folders.filter { $0.defaultOn }.map(\.name) == ["정보처리기능사 필기", "정보처리기능사 실기"])
        #expect(software.folders.first?.subject == .computing)
        #expect(StudyPreset.vocationalCertificates(.other) == nil)
    }
}
