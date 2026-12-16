import EngramCore
import Foundation

extension Scheduler {
    /// 설정의 목표 기억률로 카드의 다음 일정을 잡는다 (FSRS-6).
    /// 고르게 펴기를 켜 두면 흔들기 범위 안에서 복습이 적은 날, 쉬는 요일이 아닌 날을 고른다.
    public static func next(_ card: Card, _ rating: Rating, now: Date = Date()) -> SRSState {
        let settings = StudySettings.shared
        let balancer = settings.loadBalance || !settings.restDays.isEmpty
            ? LoadBalancer(cards: Store.shared.realCards, excluding: card.id,
                           restWeekdays: settings.restDays, now: now)
            : nil
        return schedule(card, rating, now: now, retention: settings.retention, balancer: balancer,
                        exam: Store.shared.examDate(ofDoc: card.docID, now: now))
    }
}

extension ReviewQueue {
    /// 사이드바에 보이는 순서: 폴더 순서 → 폴더 안 문서 → 폴더 밖 문서
    public static func documentRank(_ store: Store) -> [UUID: Int] {
        documentRank(folders: store.folders, documents: store.documents)
    }
}
