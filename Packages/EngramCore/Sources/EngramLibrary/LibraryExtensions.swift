import EngramCore
import Foundation

extension Scheduler {
    /// 설정의 목표 기억률로 카드의 다음 일정을 잡는다 (FSRS-6)
    public static func next(_ card: Card, _ rating: Rating, now: Date = Date()) -> SRSState {
        schedule(card, rating, now: now, retention: StudySettings.shared.retention)
    }
}

extension ReviewQueue {
    /// 사이드바에 보이는 순서: 폴더 순서 → 폴더 안 문서 → 폴더 밖 문서
    public static func documentRank(_ store: Store) -> [UUID: Int] {
        documentRank(folders: store.folders, documents: store.documents)
    }
}
