import Foundation

/// 지금 복습할 카드 고르기
public enum DueCards {
    /// 보류 제외, 기한이 된 카드만. 새 카드는 하루 한도(newSlotsLeft)까지만, 먼저 만든 것부터.
    /// 범위(docIDs)를 정하지 않으면 연습 문서 카드는 빠진다. 연습 문서의 새 카드는 한도에 세지 않는다.
    /// exam 을 주면 시험이 있는 폴더의 카드는 시험 1~3일 전에 한 번은 나오게 당긴다 (ExamSchedule).
    public static func select(from cards: [Card], now: Date, docIDs: Set<UUID>?,
                              practiceIDs: Set<UUID>, newSlotsLeft: Int?,
                              exam: ((UUID) -> Date?)? = nil) -> [Card] {
        let due = cards.filter { c in
            guard !c.isSuspended else { return false }
            let dueDate = exam.map { ExamSchedule.effectiveDue(c, exam: $0(c.docID), now: now) } ?? c.srs.due
            guard dueDate <= now else { return false }
            if let docIDs { return docIDs.contains(c.docID) }
            return !practiceIDs.contains(c.docID)
        }
        let seen = due.filter { $0.srs.phase != .new }
        let practiceNew = due.filter { $0.srs.phase == .new && practiceIDs.contains($0.docID) }
        var fresh = due.filter { $0.srs.phase == .new && !practiceIDs.contains($0.docID) }
            .sorted { $0.createdAt < $1.createdAt }
        if let slots = newSlotsLeft, fresh.count > slots { fresh = Array(fresh.prefix(max(0, slots))) }
        return seen + fresh + practiceNew
    }

    /// 오늘 더 시작할 수 있는 새 카드 수 (nil = 제한 없음)
    public static func newSlotsLeft(limit: Int, introducedToday: Int) -> Int? {
        guard limit > 0 else { return nil }
        return max(0, limit - introducedToday)
    }

    /// 오늘부터 days 일 동안 날마다 예정된 복습 수 (0번째 = 오늘, 밀린 것 포함). 새 카드·보류 카드는 뺀다.
    public static func forecast(_ cards: [Card], days: Int, now: Date, calendar: Calendar = .current) -> [Int] {
        guard days > 0 else { return [] }
        let start = calendar.startOfDay(for: now)
        // 날마다 끝나는 때를 한 번만 구한다 (카드마다 달력을 부르면 2만 장에서 0.3초쯤 걸린다)
        let ends: [Date] = (1...days).map { calendar.date(byAdding: .day, value: $0, to: start) ?? start.addingTimeInterval(Double($0) * 86_400) }
        var out = Array(repeating: 0, count: days)
        for c in cards where !c.isSuspended && c.srs.phase != .new {
            let due = c.srs.due
            guard due < ends[days - 1] else { continue }
            // due 보다 늦게 끝나는 첫날 (밀린 카드는 오늘)
            var lo = 0, hi = days - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if due < ends[mid] { hi = mid } else { lo = mid + 1 }
            }
            out[lo] += 1
        }
        return out
    }
}
