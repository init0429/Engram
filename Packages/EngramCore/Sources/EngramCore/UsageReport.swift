import Foundation

/// 사용자 테스트(v1.0)에서 참가자가 동의하고 직접 보내는 익명 통계.
///
/// 앱은 이 파일을 어디에도 저절로 보내지 않는다. 참가자가 내용을 먼저 보고 저장한 다음 직접 건넨다.
/// 넣지 않는 것: 카드·문서 내용, 제목, 폴더 이름, 학교, 메모, ID, 시각.
/// 날짜는 만든 날 하루만 넣고, 나머지는 "며칠 전", "며칠째" 같은 상대 값으로만 적는다.
/// 무엇을 재는지는 docs/USER-TEST.md 에 적었다 (이탈 지점, 복습을 이어 가는지, 실제 기억률).
public struct UsageReport: Codable, Equatable, Sendable {
    public static let currentFormat = 1
    /// 날마다 적는 기간 (오늘 포함)
    public static let days = 28

    public var format: Int
    public var appVersion: String
    /// mac, ipad, iphone
    public var platform: String
    /// 만든 날 (yyyy-MM-dd)
    public var created: String
    public var profile: Profile?
    public var funnel: Funnel
    public var library: Library
    public var activity: Activity
    public var reviews: Reviews
    public var memory: Memory
    public var settings: Settings

    /// 처음 고른 프로필 (학교·전공 분야 이름은 넣지 않는다)
    public struct Profile: Codable, Equatable, Sendable {
        public var stage: String
        public var grade: Int?
        public var goals: [String]
        public var experience: String
        public var minutesPerDay: Int
    }

    /// 어디까지 왔는지 (이탈 지점). 날 수는 첫 문서를 넣은 날부터 센다.
    public struct Funnel: Codable, Equatable, Sendable {
        public var profileDone: Bool
        public var hasDocument: Bool
        public var hasCard: Bool
        public var hasReview: Bool
        /// 첫 문서 → 첫 카드까지 걸린 날
        public var daysToFirstCard: Int?
        /// 첫 문서 → 첫 복습까지 걸린 날
        public var daysToFirstReview: Int?
        /// 첫 문서를 넣은 지 며칠째인지
        public var daysSinceStart: Int?
        /// 마지막으로 떠올리기를 한 날이 며칠 전인지
        public var lastActiveDaysAgo: Int?
    }

    public struct Library: Codable, Equatable, Sendable {
        public var documents: Int
        public var importedDocuments: Int
        public var folders: Int
        public var foldersWithExam: Int
        public var cards: Int
        public var clozeCards: Int
        public var questionCards: Int
        public var occlusionCards: Int
        public var problemCards: Int
        public var essayCards: Int
        public var sequenceCards: Int
        public var sketchCards: Int
        public var suspended: Int
        public var newCards: Int
        public var dueNow: Int
        /// 7일 넘게 밀린 카드
        public var overdueWeek: Int
    }

    public struct Activity: Codable, Equatable, Sendable {
        /// 떠올리기 기록 수, days 일 동안 날마다 (마지막이 오늘)
        public var reviewsPerDay: [Int]
        /// 문서를 읽은 시간(분), 날마다
        public var readingMinutesPerDay: [Int]
        /// 위 기간에 떠올리기를 한 날 수
        public var activeDays: Int
        /// 가장 길게 이어서 한 날 수 (전체 기록)
        public var longestRun: Int
    }

    public struct Reviews: Codable, Equatable, Sendable {
        public var total: Int
        /// 종류별: review, cram, pretest, cover, coverWrite
        public var byKind: [String: Int]
        /// 다시를 누른 비율
        public var againRate: Double?
        /// 한 장에 걸린 시간 중앙값(초)
        public var medianSeconds: Double?
        /// 확신도를 고른 비율
        public var confidenceShare: Double?
        /// 틀린 이유별 횟수
        public var mistakes: [String: Int]
    }

    public struct Memory: Codable, Equatable, Sendable {
        public var targetRetention: Double
        /// 최근 14일 실제 기억률과 기록 수
        public var recentActual: Double?
        public var recentReviews: Int
        /// 전체 기간 실제 기억률, FSRS 예측, 기록 수
        public var actual: Double?
        public var predicted: Double?
        public var reviews: Int
        /// 확신도로 맞고 틀림을 가리는 정도 (감마)
        public var calibrationGamma: Double?
        public var confidentMisses: Int
        /// 내 기록으로 맞춘 FSRS 를 쓰는지
        public var personalizedFSRS: Bool
    }

    /// 켜고 끈 기능 (값만, 키·이름은 없다)
    public struct Settings: Codable, Equatable, Sendable {
        public var newPerDay: Int
        public var askConfidence: Bool
        public var typeAnswers: Bool
        public var twoButtons: Bool
        public var guidanceAuto: Bool
        public var coaching: Bool
        public var loadBalance: Bool
        public var restDays: Int
        public var fsrsAutoFit: Bool
        /// auto, rules, claude
        public var assistant: String
        public var reminder: Bool

        public init(newPerDay: Int, askConfidence: Bool, typeAnswers: Bool, twoButtons: Bool, guidanceAuto: Bool,
                    coaching: Bool, loadBalance: Bool, restDays: Int, fsrsAutoFit: Bool, assistant: String,
                    reminder: Bool) {
            self.newPerDay = newPerDay
            self.askConfidence = askConfidence
            self.typeAnswers = typeAnswers
            self.twoButtons = twoButtons
            self.guidanceAuto = guidanceAuto
            self.coaching = coaching
            self.loadBalance = loadBalance
            self.restDays = restDays
            self.fsrsAutoFit = fsrsAutoFit
            self.assistant = assistant
            self.reminder = reminder
        }
    }

    /// 라이브러리에서 통계를 만든다. 튜토리얼 연습 문서와 그 카드·기록은 뺀다.
    public static func make(library snap: LibrarySnapshot, profile: StudyProfile?, settings: Settings,
                            retention: Double, parameters: [Double], personalizedFSRS: Bool,
                            appVersion: String, platform: String, now: Date = Date(),
                            calendar: Calendar = .current) -> UsageReport {
        let practice = Set(snap.documents.filter(\.practice).map(\.id))
        let documents = snap.documents.filter { !$0.practice }
        let cards = snap.cards.filter { !practice.contains($0.docID) }
        let log = (snap.reviewLog ?? []).filter { !practice.contains($0.docID) }.sorted { $0.date < $1.date }
        let today = calendar.startOfDay(for: now)
        func daysAgo(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
        }

        // 이탈 지점
        let start = documents.map(\.addedAt).min()
        func daysFromStart(_ date: Date?) -> Int? {
            guard let start, let date else { return nil }
            return max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                                  to: calendar.startOfDay(for: date)).day ?? 0)
        }
        let recall = log.filter { $0.effectiveKind != .cram }
        let funnel = Funnel(profileDone: profile != nil, hasDocument: !documents.isEmpty, hasCard: !cards.isEmpty,
                            hasReview: !recall.isEmpty,
                            daysToFirstCard: daysFromStart(cards.map(\.createdAt).min()),
                            daysToFirstReview: daysFromStart(recall.first?.date),
                            daysSinceStart: start.map { daysAgo($0) },
                            lastActiveDaysAgo: recall.last.map { daysAgo($0.date) })

        // 라이브러리
        let folders = snap.folders ?? []
        let live = cards.filter { !$0.isSuspended }
        let library = Library(
            documents: documents.count,
            importedDocuments: documents.filter { $0.source != nil }.count,
            folders: folders.count,
            foldersWithExam: folders.filter { $0.examDate != nil }.count,
            cards: cards.count,
            clozeCards: cards.filter { $0.kind == .cloze }.count,
            questionCards: cards.filter { $0.kind == .question && $0.problem == nil }.count,
            occlusionCards: cards.filter { $0.kind == .occlusion && $0.problem == nil }.count,
            problemCards: cards.filter { $0.problem != nil }.count,
            essayCards: cards.filter { !($0.rubric ?? []).isEmpty }.count,
            sequenceCards: cards.filter { !($0.steps ?? []).isEmpty }.count,
            sketchCards: cards.filter { $0.sketch != nil }.count,
            suspended: cards.count - live.count,
            newCards: live.filter { $0.srs.phase == .new }.count,
            dueNow: live.filter { $0.srs.phase != .new && $0.srs.due <= now }.count,
            overdueWeek: live.filter { $0.srs.phase != .new && $0.srs.due <= now.addingTimeInterval(-7 * 86_400) }.count)

        // 날마다
        var perDay = Array(repeating: 0, count: days)
        for e in recall {
            let i = days - 1 - daysAgo(e.date)
            if (0..<days).contains(i) { perDay[i] += 1 }
        }
        var reading = Array(repeating: 0, count: days)
        for (key, seconds) in snap.studySeconds ?? [:] {
            guard let date = dayFormatter(calendar).date(from: key) else { continue }
            let i = days - 1 - daysAgo(date)
            if (0..<days).contains(i) { reading[i] += Int((seconds / 60).rounded()) }
        }
        let activeDayKeys = Set(recall.map { calendar.startOfDay(for: $0.date) }).sorted()
        var longest = 0, run = 0
        var previous: Date?
        for d in activeDayKeys {
            if let p = previous, calendar.date(byAdding: .day, value: 1, to: p) == d { run += 1 } else { run = 1 }
            longest = max(longest, run)
            previous = d
        }
        let activity = Activity(reviewsPerDay: perDay, readingMinutesPerDay: reading,
                                activeDays: perDay.filter { $0 > 0 }.count, longestRun: longest)

        // 복습
        var byKind: [String: Int] = [:]
        for e in log { byKind[kindName(e.effectiveKind), default: 0] += 1 }
        let rated = log.filter { Rating(rawValue: $0.rating) != nil }
        let again = rated.filter { $0.rating == Rating.again.rawValue }.count
        let seconds = log.map(\.seconds).filter { $0 > 0 }.sorted()
        let median: Double? = seconds.isEmpty ? nil
            : (seconds.count % 2 == 1 ? seconds[seconds.count / 2]
               : (seconds[seconds.count / 2 - 1] + seconds[seconds.count / 2]) / 2)
        var mistakes: [String: Int] = [:]
        for e in log { if let m = e.mistake { mistakes[mistakeName(m), default: 0] += 1 } }
        let reviews = Reviews(total: log.count, byKind: byKind,
                              againRate: rated.isEmpty ? nil : round3(Double(again) / Double(rated.count)),
                              medianSeconds: median.map { ($0 * 10).rounded() / 10 },
                              confidenceShare: rated.isEmpty ? nil
                                : round3(Double(rated.filter { $0.confidence != nil }.count) / Double(rated.count)),
                              mistakes: mistakes)

        // 기억
        let all = StudyStats.retention(cards: cards, log: log, parameters: parameters)
        let recent = StudyStats.retention(cards: cards, log: log, parameters: parameters,
                                          since: today.addingTimeInterval(-13 * 86_400))
        let calibration = StudyStats.calibration(log: log)
        let memory = Memory(targetRetention: retention, recentActual: recent.actual.map(round3),
                            recentReviews: recent.reviews, actual: all.actual.map(round3),
                            predicted: all.predicted.map(round3), reviews: all.reviews,
                            calibrationGamma: calibration.gamma.map(round3),
                            confidentMisses: calibration.confidentMisses, personalizedFSRS: personalizedFSRS)

        let profileOut = profile.map { p in
            Profile(stage: p.stage.rawValue, grade: p.grade, goals: p.goals.map(\.rawValue).sorted(),
                    experience: p.experience.rawValue, minutesPerDay: p.minutesPerDay)
        }
        return UsageReport(format: currentFormat, appVersion: appVersion, platform: platform,
                           created: dayFormatter(calendar).string(from: now), profile: profileOut, funnel: funnel,
                           library: library, activity: activity, reviews: reviews, memory: memory, settings: settings)
    }

    /// 사람이 읽기 좋게 (키 순서 고정)
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public var text: String {
        (try? encoded()).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// 저장할 때 쓰는 이름
    public var suggestedName: String { "Engram 사용 통계 \(created).json" }

    static func kindName(_ kind: ReviewKind) -> String {
        switch kind {
        case .review: return "review"
        case .cram: return "cram"
        case .pretest: return "pretest"
        case .cover: return "cover"
        case .coverWrite: return "coverWrite"
        }
    }

    static func mistakeName(_ m: MistakeReason) -> String {
        String(describing: m)
    }

    static func round3(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }

    static func dayFormatter(_ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
}
