import Foundation
import Testing
@testable import EngramCore

@Suite("나이스 학사일정에서 시험 찾기")
struct SchoolCalendarTests {
    static func scheduleJSON(_ rows: [(String, String, String)], total: Int? = nil) -> Data {
        let r = rows.map { day, name, grades in
            """
            {"AA_YMD":"\(day)","EVENT_NM":"\(name)","ONE_GRADE_EVENT_YN":"\(grades.contains("1") ? "Y" : "N")",\
            "TW_GRADE_EVENT_YN":"\(grades.contains("2") ? "Y" : "N")","THREE_GRADE_EVENT_YN":"\(grades.contains("3") ? "Y" : "N")",\
            "SCHUL_NM":"가나고등학교"}
            """
        }.joined(separator: ",")
        return Data("""
        {"SchoolSchedule":[{"head":[{"list_total_count":\(total ?? rows.count)},\
        {"RESULT":{"CODE":"INFO-000","MESSAGE":"정상 처리되었습니다."}}]},{"row":[\(r)]}]}
        """.utf8)
    }

    @Test("응답 읽기: 행·전체 개수, 결과 없음, 오류")
    func parse() throws {
        let page = try NEIS.page(Self.scheduleJSON([("20260428", "1학기 중간고사", "123")], total: 333),
                                 service: "SchoolSchedule", as: NEIS.EventRow.self)
        #expect(page.total == 333)
        #expect(page.rows.map(\.event) == [SchoolEvent(day: "20260428", name: "1학기 중간고사", grades: [1, 2, 3])])

        let none = Data(#"{"RESULT":{"CODE":"INFO-200","MESSAGE":"해당하는 데이터가 없습니다."}}"#.utf8)
        #expect(try NEIS.page(none, service: "SchoolSchedule", as: NEIS.EventRow.self).rows.isEmpty)

        let bad = Data(#"{"RESULT":{"CODE":"ERROR-290","MESSAGE":"인증키가 유효하지 않습니다."}}"#.utf8)
        #expect(throws: NEIS.ResponseError.service(code: "ERROR-290", message: "인증키가 유효하지 않습니다.")) {
            try NEIS.page(bad, service: "SchoolSchedule", as: NEIS.EventRow.self)
        }

        let school = Data("""
        {"schoolInfo":[{"head":[{"list_total_count":1},{"RESULT":{"CODE":"INFO-000","MESSAGE":"정상"}}]},\
        {"row":[{"ATPT_OFCDC_SC_CODE":"B10","SD_SCHUL_CODE":"7000001","SCHUL_NM":"가나고등학교",\
        "SCHUL_KND_SC_NM":"고등학교","LCTN_SC_NM":"서울특별시","FOND_YMD":"19460201"}]}]}
        """.utf8)
        let s = try NEIS.page(school, service: "schoolInfo", as: NEIS.SchoolRow.self)
        #expect(s.rows.map(\.school) == [School(officeCode: "B10", code: "7000001", name: "가나고등학교",
                                               kind: "고등학교", region: "서울특별시")])
    }

    @Test("내신 시험만 고른다")
    func examNames() {
        for name in ["1학기 중간고사", "2학기 기말고사", "1차 지필평가", "2학기 2회고사", "기말고사(1일차)"] {
            #expect(NEIS.isExam(name), "\(name)")
        }
        for name in ["전국연합학력평가", "3월 모의고사", "수행평가 주간", "진단평가", "대학수학능력시험", "개교기념일"] {
            #expect(!NEIS.isExam(name), "\(name)")
        }
        #expect(NEIS.examName("1학기 기말고사(2일차)") == "1학기 기말고사")
        #expect(NEIS.examName("[3학년] 2학기 중간고사 1일차") == "2학기 중간고사")
    }

    @Test("붙은 시험 날을 한 기간으로, 학년별로")
    func periods() {
        let events = [
            SchoolEvent(day: "20260428", name: "1학기 중간고사(1일차)", grades: [1, 2, 3]),
            SchoolEvent(day: "20260429", name: "1학기 중간고사(2일차)", grades: [1, 2, 3]),
            SchoolEvent(day: "20260430", name: "1학기 중간고사(3일차)", grades: [1, 2]),
            SchoolEvent(day: "20260415", name: "전국연합학력평가", grades: [1, 2, 3]),
            // 금요일에 시작해 월·화로 이어진다
            SchoolEvent(day: "20260703", name: "1학기 기말고사", grades: [1, 2, 3]),
            SchoolEvent(day: "20260706", name: "1학기 기말고사", grades: [1, 2, 3]),
            SchoolEvent(day: "20260707", name: "1학기 기말고사", grades: [3]),
            SchoolEvent(day: "20261001", name: "2학기 중간고사", grades: []),
            // 이름이 같으면 하루 쉬고 이어져도 같은 시험
            SchoolEvent(day: "20261210", name: "2학기 기말고사", grades: []),
            SchoolEvent(day: "20261214", name: "2학기 기말고사", grades: []),
            // 이름이 다르고 나흘 떨어지면 다른 시험
            SchoolEvent(day: "20261218", name: "3학년 졸업고사", grades: [3]),
        ]
        let all = NEIS.examPeriods(events)
        #expect(all == [
            ExamPeriod(name: "1학기 중간고사", firstDay: "20260428", lastDay: "20260430"),
            ExamPeriod(name: "1학기 기말고사", firstDay: "20260703", lastDay: "20260707"),
            ExamPeriod(name: "2학기 중간고사", firstDay: "20261001", lastDay: "20261001"),
            ExamPeriod(name: "2학기 기말고사", firstDay: "20261210", lastDay: "20261214"),
            ExamPeriod(name: "3학년 졸업고사", firstDay: "20261218", lastDay: "20261218"),
        ])
        let third = NEIS.examPeriods(events, grade: 3)
        #expect(third.map(\.lastDay) == ["20260429", "20260707", "20261001", "20261214", "20261218"],
                "학년 표시가 없는 행사는 모두에게")
        #expect(NEIS.examPeriods(events, grade: 1).count == 4)
        #expect(all[1].rangeLabel == "7월 3일 ~ 7월 7일")
        #expect(all[2].rangeLabel == "10월 1일")
    }

    @Test("학년도는 3월부터 다음 해 2월까지")
    func schoolYear() {
        let cal = utcCalendar
        let dec = cal.date(from: DateComponents(year: 2026, month: 12, day: 16))!
        #expect(NEIS.schoolYear(containing: dec, calendar: cal) == ("20260301", "20270228"))
        let feb = cal.date(from: DateComponents(year: 2027, month: 2, day: 10))!
        #expect(NEIS.schoolYear(containing: feb, calendar: cal) == ("20260301", "20270228"))
        #expect(NEIS.day(dec, calendar: cal) == "20261216")
        #expect(NEIS.date("20261216", calendar: cal) == dec)
    }
}
