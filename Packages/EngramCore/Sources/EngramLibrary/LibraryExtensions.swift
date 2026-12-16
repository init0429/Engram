import EngramCore
import Foundation

extension Scheduler {
    /// 설정의 목표 기억률로 카드의 다음 일정을 잡는다 (FSRS-6).
    /// 고르게 펴기를 켜 두면 흔들기 범위 안에서 복습이 적은 날, 쉬는 요일이 아닌 날을 고른다.
    public static func next(_ card: Card, _ rating: Rating, now: Date = Date()) -> SRSState {
        next(card, rating, now: now, in: Store.shared)
    }

    /// 이 저장소의 카드로 부하를 나누고 시험 날짜를 본다 (테스트는 임시 저장소를 넘긴다)
    public static func next(_ card: Card, _ rating: Rating, now: Date, in store: Store) -> SRSState {
        let settings = StudySettings.shared
        let balancer = settings.loadBalance || !settings.restDays.isEmpty
            ? LoadBalancer(cards: store.realCards, excluding: card.id,
                           restWeekdays: settings.restDays, now: now)
            : nil
        return schedule(card, rating, now: now, retention: settings.retention, balancer: balancer,
                        exam: store.examDate(ofDoc: card.docID, now: now))
    }
}

extension ReviewQueue {
    /// 사이드바에 보이는 순서: 폴더 순서 → 폴더 안 문서 → 폴더 밖 문서
    public static func documentRank(_ store: Store) -> [UUID: Int] {
        documentRank(folders: store.folders, documents: store.documents)
    }
}
