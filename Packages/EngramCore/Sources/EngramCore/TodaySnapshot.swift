import Foundation

/// 오늘 할 일 한눈에 (v0.12): iPhone '오늘' 화면, 홈·잠금 화면 위젯, '10분 복습' 바로가기가 같이 쓴다.
/// 위젯은 앱과 다른 프로세스라, 앱이 이 값을 App Group 폴더에 파일로 적어 두고 위젯이 읽는다.
/// 앱을 열지 않아도 위젯 숫자가 맞도록, 곧 복습할 때가 되는 카드의 시각(upcoming)을 같이 적어 두고 시간을 앞당겨 계산한다.
public struct TodaySnapshot: Codable, Equatable, Sendable {
    /// 다가오는 시험 (폴더의 시험 날짜)
    public struct Exam: Codable, Equatable, Sendable {
        public var name: String
        public var date: Date

        public init(name: String, date: Date) {
            self.name = name
            self.date = date
        }

        /// now 날부터 며칠 남았는지 (오늘이면 0, 지났으면 음수)
        public func days(from now: Date, calendar: Calendar = .current) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? -1
        }

        public func label(now: Date, calendar: Calendar = .current) -> String {
            let d = days(from: now, calendar: calendar)
            return d == 0 ? "\(name) D-DAY" : "\(name) D-\(d)"
        }
    }

    /// 앱이 이 값을 만든 때
    public var made: Date
    /// 지금 풀 카드 (오늘 새 카드 몫 포함)
    public var due: Int
    /// 그중 새 카드
    public var newCards: Int
    /// 오늘 이미 복습한 카드
    public var reviewedToday: Int
    /// 아직 때가 안 된 카드가 복습할 때가 되는 시각 (가까운 순, 앞 며칠 몫만)
    public var upcoming: [Date]
    /// 다가오는 시험 (가까운 순, 몇 개만)
    public var exams: [Exam]
    /// 두 번 이상 틀린 문제
    public var mistakes: Int
    /// 카드 한 장에 드는 시간(초)
    public var secondsPerCard: Double

    public init(made: Date, due: Int, newCards: Int, reviewedToday: Int, upcoming: [Date], exams: [Exam],
                mistakes: Int, secondsPerCard: Double) {
        self.made = made
        self.due = due
        self.newCards = newCards
        self.reviewedToday = reviewedToday
        self.upcoming = upcoming
        self.exams = exams
        self.mistakes = mistakes
        self.secondsPerCard = secondsPerCard
    }

    /// 적어 둘 앞날 카드 수와 기간 (위젯 파일이 커지지 않게)
    public static let upcomingLimit = 400
    public static let upcomingDays = 3.0

    /// due: 지금 풀 카드, later: 아직 때가 안 된 카드 (보류 제외), folders: 시험 날짜를 찾을 폴더
    public static func make(due: [Card], later: [Card], secondsPerCard: Double, reviewedToday: Int,
                            folders: [Folder], mistakes: Int, now: Date, calendar: Calendar = .current) -> TodaySnapshot {
        let horizon = now.addingTimeInterval(upcomingDays * 86_400)
        let upcoming = later.map(\.srs.due).filter { $0 > now && $0 <= horizon }.sorted().prefix(upcomingLimit)
        let exams = folders.compactMap { f -> Exam? in
            guard let d = f.examDate else { return nil }
            let exam = Exam(name: f.name, date: d)
            return exam.days(from: now, calendar: calendar) >= 0 ? exam : nil
        }
        .sorted { $0.date != $1.date ? $0.date < $1.date : $0.name < $1.name }
        return TodaySnapshot(made: now, due: due.count, newCards: due.filter { $0.srs.phase == .new }.count,
                             reviewedToday: reviewedToday, upcoming: Array(upcoming), exams: Array(exams.prefix(3)),
                             mistakes: mistakes, secondsPerCard: max(1, secondsPerCard))
    }

    // MARK: 시간을 앞당겨 보기 (위젯)

    /// date 때의 모습: 그사이 때가 된 카드를 더하고, 날이 바뀌었으면 오늘 복습 수를 0으로, 지난 시험은 뺀다.
    /// 새 카드 몫은 앱을 열어야 알 수 있어 그대로 둔다.
    public func at(_ date: Date, calendar: Calendar = .current) -> TodaySnapshot {
        guard date > made else { return self }
        var s = self
        let arrived = upcoming.prefix { $0 <= date }.count
        s.due += arrived
        s.upcoming.removeFirst(arrived)
        if !calendar.isDate(made, inSameDayAs: date) { s.reviewedToday = 0 }
        s.exams = exams.filter { $0.days(from: date, calendar: calendar) >= 0 }
        return s
    }

    /// 다음에 숫자가 바뀌는 때 (다음 카드가 때가 되거나 자정, 이른 쪽)
    public func nextChange(after now: Date, calendar: Calendar = .current) -> Date {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        guard let next = upcoming.first(where: { $0 > now }) else { return midnight }
        return min(next, midnight)
    }

    /// 위젯 타임라인에 넣을 때들: 지금부터 숫자가 바뀌는 때마다 (최소 간격을 두고, count 개까지)
    public func timeline(from now: Date, count: Int = 24, minimumGap: TimeInterval = 15 * 60,
                         calendar: Calendar = .current) -> [Date] {
        var dates = [now]
        var t = now
        while dates.count < count {
            let next = max(nextChange(after: t, calendar: calendar), t.addingTimeInterval(minimumGap))
            dates.append(next)
            t = next
        }
        return dates
    }

    // MARK: 보여 줄 값

    /// 다 푸는 데 걸릴 것 같은 시간(분)
    public var minutes: Int {
        due == 0 ? 0 : max(1, Int((Double(due) * secondsPerCard / 60).rounded(.up)))
    }

    /// 다음 복습할 카드가 생기는 때
    public var nextDue: Date? { upcoming.first }

    /// 가장 가까운 시험
    public var exam: Exam? { exams.first }

    /// minutes 분 동안 풀 수 있는 카드 수 (적어도 1장, 지금 풀 카드보다 많지 않게)
    public func cards(forMinutes minutes: Int) -> Int {
        guard due > 0 else { return 0 }
        return min(due, max(1, Int(Double(minutes * 60) / secondsPerCard)))
    }

    /// 첫 줄
    public var headline: String {
        if due == 0 { return reviewedToday > 0 ? "오늘 복습 끝" : "복습할 카드 없음" }
        return "복습 \(due)장"
    }

    /// 둘째 줄
    public func detail(now: Date) -> String {
        if due > 0 { return "약 \(minutes)분" + (newCards > 0 ? " · 새 카드 \(newCards)장" : "") }
        if let next = nextDue, next > now { return "다음 복습 " + Scheduler.label(from: now, to: next) + " 뒤" }
        return reviewedToday > 0 ? "오늘 \(reviewedToday)장 복습했어요" : "문서를 칠하면 카드가 생겨요"
    }

    /// 앱이 만든 지 하루가 넘었으면 새 카드 몫·틀린 문제 수가 맞지 않을 수 있다
    public func isStale(now: Date, calendar: Calendar = .current) -> Bool {
        !calendar.isDate(made, inSameDayAs: now)
    }

    /// 만든 때만 다르면 같은 내용 (위젯을 괜히 다시 그리지 않게)
    public func sameContent(as other: TodaySnapshot) -> Bool {
        var a = self
        a.made = other.made
        return a == other
    }

    // MARK: 파일

    public static let fileName = "today.json"

    public func encoded() -> Data? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return try? e.encode(self)
    }

    public static func decode(_ data: Data) -> TodaySnapshot? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(TodaySnapshot.self, from: data)
    }

    #if os(macOS) || os(iOS)
    /// 앱과 위젯이 같이 보는 파일 자리 (App Group 을 아직 정하지 않았거나 등록하지 않았으면 nil)
    public static func sharedURL(group: String?) -> URL? {
        guard let group, !group.isEmpty, !group.hasPrefix("$(") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent(fileName)
    }

    /// Info.plist 의 EngramAppGroup (project.yml 의 ENGRAM_APP_GROUP)
    public static var appGroup: String? {
        Bundle.main.object(forInfoDictionaryKey: "EngramAppGroup") as? String
    }

    public static func load(group: String? = appGroup) -> TodaySnapshot? {
        guard let url = sharedURL(group: group), let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    /// 내용이 바뀌었거나 날이 바뀌었을 때만 적는다. 적었으면 true.
    @discardableResult
    public func save(group: String? = appGroup) -> Bool {
        guard let url = Self.sharedURL(group: group) else { return false }
        if let old = Self.load(group: group), old.sameContent(as: self),
           Calendar.current.isDate(old.made, inSameDayAs: made) { return false }
        guard let data = encoded() else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
    #endif
}
