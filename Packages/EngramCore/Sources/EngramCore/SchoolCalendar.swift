import Foundation

/// 나이스 교육정보 개방 포털(open.neis.go.kr)의 학교 정보·학사일정에서 시험 기간을 찾는다.
/// 네트워크는 EngramLibrary 의 `NEISClient` 가 하고, 여기는 응답을 읽고 시험 기간을 묶는 순수 함수만 둔다.
public struct School: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// 시도교육청 코드 (ATPT_OFCDC_SC_CODE)
    public var officeCode: String
    /// 학교 코드 (SD_SCHUL_CODE)
    public var code: String
    public var name: String
    /// 중학교, 고등학교 …
    public var kind: String
    /// 서울특별시 …
    public var region: String

    public var id: String { officeCode + "/" + code }

    public init(officeCode: String, code: String, name: String, kind: String = "", region: String = "") {
        self.officeCode = officeCode
        self.code = code
        self.name = name
        self.kind = kind
        self.region = region
    }
}

/// 학사일정 하루치 행사
public struct SchoolEvent: Equatable, Sendable {
    /// yyyyMMdd
    public var day: String
    public var name: String
    /// 이 행사에 해당하는 학년 (나이스가 'Y'로 표시한 학년). 비어 있으면 모른다.
    public var grades: Set<Int>

    public init(day: String, name: String, grades: Set<Int> = []) {
        self.day = day
        self.name = name
        self.grades = grades
    }
}

/// 며칠에 걸친 시험 한 번 (예: 1학기 기말고사 7/1~7/4)
public struct ExamPeriod: Equatable, Sendable, Identifiable {
    public var name: String
    /// yyyyMMdd
    public var firstDay: String
    public var lastDay: String

    public var id: String { firstDay + name }

    public init(name: String, firstDay: String, lastDay: String) {
        self.name = name
        self.firstDay = firstDay
        self.lastDay = lastDay
    }
}

public enum NEIS {
    public static let base = "https://open.neis.go.kr/hub/"

    /// 응답 한 쪽: 행과 전체 개수
    public struct Page<Row: Decodable>: Decodable {
        public var rows: [Row]
        public var total: Int
    }

    public enum ResponseError: Error, Equatable {
        /// 나이스가 돌려준 오류 (예: ERROR-290 인증키가 유효하지 않음)
        case service(code: String, message: String)
        case unreadable
    }

    /// 응답을 읽는다. 결과가 없으면(INFO-200) 빈 쪽을 돌려준다.
    /// 성공: `{"<service>":[{"head":[{"list_total_count":N},{"RESULT":{...}}]},{"row":[...]}]}`
    /// 실패·없음: `{"RESULT":{"CODE":"INFO-200","MESSAGE":"..."}}`
    public static func page<Row: Decodable>(_ data: Data, service: String, as: Row.Type) throws -> Page<Row> {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ResponseError.unreadable
        }
        if let result = obj["RESULT"] as? [String: Any] {
            let code = result["CODE"] as? String ?? ""
            if code == "INFO-200" { return Page(rows: [], total: 0) }
            throw ResponseError.service(code: code, message: result["MESSAGE"] as? String ?? "")
        }
        guard let parts = obj[service] as? [[String: Any]] else { throw ResponseError.unreadable }
        var total = 0
        var rowsJSON: Any = []
        for part in parts {
            if let head = part["head"] as? [[String: Any]] {
                for h in head {
                    if let n = h["list_total_count"] as? Int { total = n }
                    if let r = h["RESULT"] as? [String: Any], let code = r["CODE"] as? String, code != "INFO-000" {
                        throw ResponseError.service(code: code, message: r["MESSAGE"] as? String ?? "")
                    }
                }
            }
            if let row = part["row"] { rowsJSON = row }
        }
        let rowData = try JSONSerialization.data(withJSONObject: rowsJSON)
        guard let rows = try? JSONDecoder().decode([Row].self, from: rowData) else { throw ResponseError.unreadable }
        return Page(rows: rows, total: total)
    }

    // MARK: 행 모양

    public struct SchoolRow: Decodable {
        let ATPT_OFCDC_SC_CODE: String
        let SD_SCHUL_CODE: String
        let SCHUL_NM: String
        let SCHUL_KND_SC_NM: String?
        let LCTN_SC_NM: String?

        public var school: School {
            School(officeCode: ATPT_OFCDC_SC_CODE, code: SD_SCHUL_CODE, name: SCHUL_NM,
                   kind: SCHUL_KND_SC_NM ?? "", region: LCTN_SC_NM ?? "")
        }
    }

    public struct EventRow: Decodable {
        let AA_YMD: String
        let EVENT_NM: String
        let ONE_GRADE_EVENT_YN: String?
        let TW_GRADE_EVENT_YN: String?
        let THREE_GRADE_EVENT_YN: String?

        public var event: SchoolEvent {
            var grades: Set<Int> = []
            for (g, flag) in [(1, ONE_GRADE_EVENT_YN), (2, TW_GRADE_EVENT_YN), (3, THREE_GRADE_EVENT_YN)]
            where flag == "Y" { grades.insert(g) }
            return SchoolEvent(day: AA_YMD, name: EVENT_NM.trimmingCharacters(in: .whitespaces), grades: grades)
        }
    }

    // MARK: 시험 찾기

    /// 내신 시험인지: '중간고사·기말고사·지필평가' 같은 이름. 모의고사·학력평가·수행평가는 뺀다.
    public static func isExam(_ name: String) -> Bool {
        let n = name.replacingOccurrences(of: " ", with: "")
        if ["모의", "학력평가", "수행", "연합", "진단", "대학수학능력", "수능"].contains(where: n.contains) { return false }
        return n.contains("고사") || n.contains("지필")
    }

    /// 시험 이름에서 '(1일차)', '1일차', '[3학년]' 같은 꾸밈을 뗀다
    public static func examName(_ name: String) -> String {
        var n = name
        for (open, close) in [("(", ")"), ("[", "]"), ("<", ">")] {
            while let a = n.range(of: open), let b = n.range(of: close, range: a.upperBound..<n.endIndex) {
                n.removeSubrange(a.lowerBound..<b.upperBound)
            }
        }
        if let r = n.range(of: #"\s*\d+\s*일\s*차"#, options: .regularExpression) { n.removeSubrange(r) }
        return n.trimmingCharacters(in: .whitespaces)
    }

    /// 시험 날들을 시험 기간으로 묶는다. 사흘 안쪽으로 붙은 날(주말 사이)은 같은 시험이고,
    /// 이름이 같으면 일주일 안쪽(중간에 쉬는 날이 낀 시험)까지 같은 시험으로 본다.
    /// 학년을 주면 그 학년 행사만 본다 (학년 표시가 없는 행사는 모두에게 해당한다고 본다).
    public static func examPeriods(_ events: [SchoolEvent], grade: Int? = nil) -> [ExamPeriod] {
        let exams = events
            .filter { isExam($0.name) }
            .filter { e in grade.map { e.grades.isEmpty || e.grades.contains($0) } ?? true }
            .sorted { $0.day < $1.day }
        var out: [ExamPeriod] = []
        for e in exams {
            if var last = out.last, let gap = daysBetween(last.lastDay, e.day),
               gap <= 3 || (gap <= 7 && examName(e.name) == last.name) {
                if e.day > last.lastDay { last.lastDay = e.day }
                out[out.count - 1] = last
            } else {
                out.append(ExamPeriod(name: examName(e.name), firstDay: e.day, lastDay: e.day))
            }
        }
        return out
    }

    // MARK: 날짜

    private static func parts(_ day: String) -> DateComponents? {
        guard day.count == 8, let n = Int(day) else { return nil }
        return DateComponents(year: n / 10000, month: n / 100 % 100, day: n % 100)
    }

    /// yyyyMMdd → 그 날 0시 (주어진 달력 기준)
    public static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        parts(day).flatMap { calendar.date(from: $0) }
    }

    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func daysBetween(_ a: String, _ b: String) -> Int? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let x = date(a, calendar: cal), let y = date(b, calendar: cal) else { return nil }
        return cal.dateComponents([.day], from: x, to: y).day
    }

    /// 이 날이 들어 있는 학년도 (3월 1일 ~ 다음 해 2월 말)
    public static func schoolYear(containing date: Date, calendar: Calendar = .current) -> (from: String, to: String) {
        let c = calendar.dateComponents([.year, .month], from: date)
        let year = (c.month ?? 1) >= 3 ? (c.year ?? 2000) : (c.year ?? 2000) - 1
        return (String(format: "%04d0301", year), String(format: "%04d0228", year + 1))
    }
}

extension ExamPeriod {
    /// "7월 1일 ~ 7월 4일" 같은 짧은 날짜
    public var rangeLabel: String {
        func md(_ d: String) -> String {
            guard let n = Int(d) else { return d }
            return "\(n / 100 % 100)월 \(n % 100)일"
        }
        return firstDay == lastDay ? md(firstDay) : "\(md(firstDay)) ~ \(md(lastDay))"
    }
}
