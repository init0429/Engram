import Foundation

/// 날마다 복습 양을 고르게 편다 (load balancing). 쉬는 요일(easy days)에는 되도록 잡지 않는다.
///
/// FSRS 는 같은 날 만든 카드가 한날에 몰리지 않게 간격을 조금 흔든다(fuzz). 그 범위 안에서 아무 날이나 고르는 대신,
/// 이미 잡힌 복습이 적은 날일수록, 간격이 짧을수록 더 자주 고른다. Anki 24.11 의 load balancer 와 같은 생각이다
/// (날마다 가중치 = 1/(그날 복습 + 1)² × 1/간격, 그 가중치대로 무작위로 고른다).
/// 간격 범위 안에서만 움직여서 기억률은 거의 바뀌지 않는다.
public struct LoadBalancer: Sendable {
    /// 오늘부터 며칠째(0 = 오늘)에 복습이 몇 장 잡혀 있는지
    public var counts: [Int: Int]
    /// 쉬는 요일 (1 = 일요일 … 7 = 토요일)
    public var restWeekdays: Set<Int>
    public var today: Date
    public var calendar: Calendar

    public init(counts: [Int: Int], restWeekdays: Set<Int> = [], now: Date, calendar: Calendar = .current) {
        self.counts = counts
        self.restWeekdays = restWeekdays
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
    }

    /// 카드들의 다음 복습 날로 센다 (새 카드·보류 카드·이 카드는 뺀다)
    public init(cards: [Card], excluding: UUID? = nil, restWeekdays: Set<Int> = [], now: Date,
                calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        var counts: [Int: Int] = [:]
        for c in cards where c.id != excluding && !c.isSuspended && c.srs.phase != .new {
            let d = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: c.srs.due)).day ?? 0
            counts[max(0, d), default: 0] += 1
        }
        self.init(counts: counts, restWeekdays: restWeekdays, now: now, calendar: calendar)
    }

    /// 범위(일) 안에서 날을 고른다. u 는 0..<1 난수 (같은 u 면 같은 날).
    public func pick(_ range: ClosedRange<Int>, from now: Date, u: Double) -> Int {
        guard range.lowerBound < range.upperBound else { return range.lowerBound }
        let base = calendar.startOfDay(for: now)
        var candidates: [(days: Int, weight: Double, rest: Bool)] = []
        for days in range {
            let date = base.addingTimeInterval(Double(days) * 86_400 + 43_200)
            let offset = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? days
            let load = Double(counts[offset] ?? 0)
            let weight = 1 / ((load + 1) * (load + 1)) / Double(max(1, days))
            let rest = restWeekdays.contains(calendar.component(.weekday, from: date))
            candidates.append((days, weight, rest))
        }
        // 쉬는 요일이 아닌 날이 있으면 그날들 중에서만
        let pool = candidates.contains { !$0.rest } && candidates.contains { $0.rest }
            ? candidates.filter { !$0.rest } : candidates
        let total = pool.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return pool[0].days }
        var target = min(max(u, 0), 0.999_999_999) * total
        for c in pool {
            target -= c.weight
            if target < 0 { return c.days }
        }
        return pool[pool.count - 1].days
    }
}

/// 복귀 모드: 며칠 쉬고 돌아와 밀린 복습이 많으면 며칠에 나눠서, 잊었을 것 같은 카드부터 낸다.
public struct ComebackPlan: Codable, Equatable, Sendable {
    /// 시작한 날
    public var start: Date
    /// 이 시각(마지막 날 다음 날 자정) 전까지 나눠서 낸다
    public var until: Date
    /// 시작할 때 밀린 장수
    public var backlog: Int
    /// 쉰 날 수
    public var daysAway: Int

    public init(start: Date, until: Date, backlog: Int, daysAway: Int) {
        self.start = start
        self.until = until
        self.backlog = backlog
        self.daysAway = daysAway
    }

    /// 며칠에 나누는지
    public func days(calendar: Calendar = .current) -> Int {
        max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: until).day ?? 1)
    }
}

public enum Comeback {
    /// 이만큼 쉬어야 복귀 모드를 생각한다
    public static let minDaysAway = 3
    /// 하루 몫을 이보다 작게 잡지 않는다
    public static let minDaily = 20
    /// 길어도 이만큼에 나눈다
    public static let maxDays = 7

    /// 새로 복귀 모드를 시작할지. 3일 넘게 쉬었고, 밀린 복습이 평소 하루 양의 두 배(적어도 40장)를 넘을 때.
    /// 하루 몫이 평소 양 안팎이 되도록 2~7일에 나눈다.
    public static func plan(dueReviews: Int, lastStudy: Date?, typicalDaily: Int, now: Date,
                            calendar: Calendar = .current) -> ComebackPlan? {
        guard let lastStudy else { return nil }
        let today = calendar.startOfDay(for: now)
        let away = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastStudy), to: today).day ?? 0
        let daily = max(typicalDaily, minDaily)
        guard away >= minDaysAway, dueReviews > 2 * daily else { return nil }
        let days = min(maxDays, max(2, Int((Double(dueReviews) / Double(daily)).rounded(.up))))
        guard let until = calendar.date(byAdding: .day, value: days, to: today) else { return nil }
        return ComebackPlan(start: now, until: until, backlog: dueReviews, daysAway: away)
    }

    /// 오늘 더 낼 복습 카드 수: 오늘 아침에 밀려 있던 양(남은 것 + 오늘 한 것)을 남은 날로 나눈 몫에서 오늘 한 것을 뺀다.
    /// 그래서 오늘 몫을 다 하면 0 이 되고, 내일 다시 나눈다. 계획이 끝났으면 nil.
    /// - Parameters:
    ///   - dueReviews: 지금 밀린 복습 단계 카드 수 (익히는 중인 카드는 빼고 센다)
    ///   - doneToday: 오늘 이미 푼 복습 수
    public static func todayShare(_ plan: ComebackPlan, dueReviews: Int, doneToday: Int = 0, now: Date,
                                  calendar: Calendar = .current) -> Int? {
        guard now < plan.until else { return nil }
        let left = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: plan.until).day ?? 1)
        let morning = dueReviews + max(0, doneToday)
        return max(0, Int((Double(morning) / Double(left)).rounded(.up)) - max(0, doneToday))
    }

    /// 익히는 중인 카드를 먼저, 그다음 지금 떠올릴 확률이 낮은 카드부터
    public static func prioritized(_ cards: [Card], now: Date) -> [Card] {
        cards.sorted { a, b in
            let la = a.srs.phase == .learning || a.srs.phase == .relearning
            let lb = b.srs.phase == .learning || b.srs.phase == .relearning
            if la != lb { return la }
            let ra = a.retrievability(now: now) ?? 0, rb = b.retrievability(now: now) ?? 0
            if ra != rb { return ra < rb }
            return a.srs.due < b.srs.due
        }
    }

    /// 평소 하루 복습 양: 최근 14일 중 공부한 날의 평균 (없으면 nil)
    public static func typicalDaily(activity: [String: Int], now: Date, calendar: Calendar = .current,
                                    key: (Date) -> String) -> Int? {
        let today = calendar.startOfDay(for: now)
        var days: [Int] = []
        for i in 1...14 {
            guard let d = calendar.date(byAdding: .day, value: -i, to: today), let n = activity[key(d)], n > 0 else { continue }
            days.append(n)
        }
        guard !days.isEmpty else { return nil }
        let total: Int = days.reduce(0, +)
        let mean: Double = Double(total) / Double(days.count)
        return Int(mean.rounded())
    }
}

extension DueCards {
    /// 복귀 모드에서 오늘 낼 카드: 새 카드는 쉬고, 익히는 중인 카드는 다 내고,
    /// 복습 단계 카드는 떠올릴 확률이 낮은 것부터 share 장
    public static func comebackSelection(_ due: [Card], share: Int, now: Date) -> [Card] {
        let learning = due.filter { $0.srs.phase == .learning || $0.srs.phase == .relearning }
        let review = due.filter { $0.srs.phase == .review }
        return learning + Array(Comeback.prioritized(review, now: now).prefix(max(0, share)))
    }
}

/// 시험에 맞춘 일정: 시험이 있는 폴더의 카드는 시험 1~3일 전에 한 번은 꼭 다시 본다.
///
/// 가장 좋은 복습 간격은 시험까지 남은 기간에 따라 달라서(Cepeda 외 2008), 다음 복습이 시험을 넘어가면
/// 시험 직전으로 당긴다. 시험 전 복습 날은 카드마다 1~3일 전 중 하루로 정해 두어 전날에 몰리지 않게 한다.
/// 시험 전 복습을 마쳤거나 시험이 지나면 평소 FSRS 일정으로 돌아간다.
public enum ExamSchedule {
    /// 시험 전 복습을 나눠 놓는 날 수 (시험 1~3일 전)
    public static let windowDays = 3

    /// 이 카드의 시험 전 복습 날 (그날 0시)
    public static func target(card: UUID, exam: Date, calendar: Calendar = .current) -> Date {
        var rng = SeededGenerator(card: card, reps: 0)
        let lead = 1 + Int(rng.next() % UInt64(windowDays))
        let examDay = calendar.startOfDay(for: exam)
        return calendar.date(byAdding: .day, value: -lead, to: examDay) ?? examDay
    }

    /// 다음 복습 간격(일)을 시험에 맞춘다: 시험 전 복습 날을 넘기면 그날로 당긴다.
    /// 이미 시험 전 복습 날에 들어왔거나 시험이 지났으면 그대로.
    public static func capInterval(days: Int, card: UUID, now: Date, exam: Date?,
                                   calendar: Calendar = .current) -> Int {
        guard let exam, now < calendar.startOfDay(for: exam) else { return days }
        let today = calendar.startOfDay(for: now)
        let t = target(card: card, exam: exam, calendar: calendar)
        guard today < t else { return days }
        let until = calendar.dateComponents([.day], from: today, to: t).day ?? days
        return max(1, min(days, until))
    }

    /// 복습할 때가 됐는지 볼 기한: 시험 전 복습 날을 넘겨 잡힌 카드는 그날로 당긴다
    /// (그날 이후에 이미 봤으면 그대로).
    public static func effectiveDue(_ card: Card, exam: Date?, now: Date, calendar: Calendar = .current) -> Date {
        guard let exam, card.srs.phase != .new, now < calendar.startOfDay(for: exam) else { return card.srs.due }
        let t = target(card: card.id, exam: exam, calendar: calendar)
        if let last = card.srs.lastReview, last >= t { return card.srs.due }
        return min(card.srs.due, t)
    }
}
