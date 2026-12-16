import Foundation

/// 예전 저장 형식의 카드를 지금 형식으로 옮긴다
public enum CardMigration {
    /// v0.7.1 까지의 FSRS-4.5 기억 상태 → FSRS-6.
    ///
    /// 복습 기록이 온전한 카드(일정에 들어간 기록 수 = 복습 횟수)는 그 기록을 FSRS-6 으로 처음부터 다시 풀어
    /// 기억 안정도·난이도를 새로 계산한다 (Anki 가 FSRS 버전을 바꿀 때 하는 방식).
    /// 기록이 잘렸거나 없는 카드는 예전 값을 그대로 쓴다. 두 버전 모두 '안정도만큼 지나면 90%' 로 정의가 같아서
    /// 값을 그대로 옮겨도 뜻이 통한다.
    /// 어느 쪽이든 다음 복습 날짜(due)와 복습·잊은 횟수는 바꾸지 않는다. 업데이트하자마자 복습량이 확 바뀌지 않게.
    public static func toFSRS6(cards: [Card], log: [ReviewEvent], retention: Double = FSRS.defaultRetention)
        -> (cards: [Card], recomputed: Int, kept: Int) {
        let fsrs = FSRS(desiredRetention: retention, enableFuzz: false)
        var byCard: [UUID: [ReviewEvent]] = [:]
        for e in log where e.cram != true {
            byCard[e.cardID, default: []].append(e)
        }
        var recomputed = 0, kept = 0
        let out = cards.map { card -> Card in
            var c = card
            if c.srs.phase == .new {
                c.srs.step = nil
                return c
            }
            let events = (byCard[c.id] ?? []).sorted { $0.date < $1.date }
            // 처음부터 다시(초기화)한 카드는 앞쪽 기록이 남아 있으니 마지막 reps 개만 본다
            if c.srs.reps > 0, events.count >= c.srs.reps,
               let replayed = replay(events.suffix(c.srs.reps), fsrs: fsrs) {
                c.srs.stability = replayed.stability
                c.srs.difficulty = replayed.difficulty
                if replayed.phase == c.srs.phase { c.srs.step = replayed.step }
                recomputed += 1
            } else {
                kept += 1
            }
            c.srs.stability = max(c.srs.stability, FSRS.stabilityMin)
            c.srs.difficulty = min(max(c.srs.difficulty, FSRS.minDifficulty), FSRS.maxDifficulty)
            switch c.srs.phase {
            case .learning, .relearning:
                if c.srs.step == nil { c.srs.step = 0 }
            case .review, .new:
                c.srs.step = nil
            }
            return c
        }
        return (out, recomputed, kept)
    }

    /// 기록을 처음부터 다시 풀어 본 결과 (평가 값이 이상하면 nil)
    static func replay<S: Sequence>(_ events: S, fsrs: FSRS) -> SRSState? where S.Element == ReviewEvent {
        var state = SRSState()
        var rng = SystemRandomNumberGenerator()   // 흔들기를 끈 FSRS 라 쓰이지 않는다
        for e in events {
            guard let rating = Rating(rawValue: e.rating) else { return nil }
            state = fsrs.review(state, rating, now: e.date, using: &rng)
        }
        return state
    }
}
