import Foundation

/// 복습 기록으로 카드 일정을 다시 푼다 (v0.12 동기화).
///
/// 동기화는 카드마다 나중에 고친 것만 남긴다. 두 기기에서 같은 카드를 따로 복습하면
/// 한 기기의 복습이 일정에서 빠진다. 복습 기록은 모두 합치니, 합친 기록이 카드 일정보다
/// 많으면 그 기록대로 일정을 다시 푼다.
public enum ScheduleReplay {
    /// 이 카드 일정에 들어가는 기록: 일정을 바꾸는 종류, 맞는 평가 값, 초기화한 뒤의 것만, 날짜순
    public static func events(of card: Card, in log: [ReviewEvent]) -> [ReviewEvent] {
        log.filter { e in
            e.cardID == card.id && e.effectiveKind.affectsSchedule && Rating(rawValue: e.rating) != nil
                && (card.resetAt.map { e.date > $0 } ?? true)
        }
        .sorted { $0.date < $1.date }
    }

    /// 기록이 일정보다 많을 때만 다시 푼다.
    /// - 같으면 이미 다 들어간 것이라 그대로 둔다 (부하 분산·시험 날짜로 고른 간격도 그대로).
    /// - 적으면 예전 기록이 잘렸거나 가져온 카드라 그대로 둔다.
    /// - 마지막 복습까지의 기록 수가 일정의 복습 수와 같으면, 그 뒤 기록만 이어서 푼다.
    ///   아니면 (같은 때 두 기기에서 복습했으면) 처음부터 푼다.
    /// 간격 흔들기는 카드 ID·복습 횟수로 정해지니 두 기기가 같은 답을 낸다.
    public static func reconcile(_ card: Card, events log: [ReviewEvent], retention: Double) -> Card {
        let own = events(of: card, in: log)
        guard own.count > card.srs.reps else { return card }

        var start = SRSState()
        var rest = own[...]
        if card.srs.reps > 0, let last = card.srs.lastReview {
            let applied = own.prefix { $0.date <= last.addingTimeInterval(0.001) }.count
            if applied == card.srs.reps {
                start = card.srs
                rest = own.dropFirst(applied)
            }
        }

        var replayed = card
        replayed.srs = start
        for e in rest {
            guard let rating = Rating(rawValue: e.rating) else { return card }
            replayed.srs = Scheduler.schedule(replayed, rating, now: e.date, retention: retention)
        }
        return replayed
    }

    /// v0.12 전에 '처음부터 다시' 한 카드는 초기화한 때가 없어서, 예전 기록까지 다시 풀면 초기화가 풀린다.
    /// 한 기기 안에서 기록이 일정보다 많은 카드는 지금 일정을 기준으로 삼는다:
    /// 일정에 든 마지막 reps 개 기록 바로 앞을 초기화한 때로 적는다. 몇 번 해도 같다.
    public static func baseline(cards: [Card], log: [ReviewEvent]) -> (cards: [Card], marked: Int) {
        let byCard = Dictionary(grouping: log, by: \.cardID)
        var marked = 0
        let out = cards.map { card -> Card in
            guard let events = byCard[card.id] else { return card }
            let own = Self.events(of: card, in: events)
            guard own.count > card.srs.reps else { return card }
            var c = card
            c.resetAt = own[own.count - card.srs.reps - 1].date
            marked += 1
            return c
        }
        return (out, marked)
    }

    /// 여러 카드를 한 번에 (기록을 카드별로 한 번만 나눈다)
    public static func reconcile(cards: [Card], log: [ReviewEvent], retention: Double) -> [Card] {
        let byCard = Dictionary(grouping: log, by: \.cardID)
        return cards.map { card in
            guard let events = byCard[card.id] else { return card }
            return reconcile(card, events: events, retention: retention)
        }
    }
}
