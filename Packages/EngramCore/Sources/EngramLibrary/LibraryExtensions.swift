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

// MARK: 오늘 할 일 (iPhone 오늘 화면·위젯)

extension Store {
    /// 고른 폴더들에 든 문서 (연습 문서 제외). 집중 모드 필터에 쓴다.
    public func docIDs(inFolders folderIDs: Set<UUID>) -> Set<UUID> {
        Set(documents.filter { doc in
            guard let f = doc.folderID else { return false }
            return folderIDs.contains(f) && !doc.practice
        }.map(\.id))
    }

    /// 지금 복습할 카드. scope 가 있으면 그 문서들 것만 (집중 모드).
    public func dueCards(scope: Set<UUID>?, now: Date = Date()) -> [Card] {
        guard let scope else { return dueCards(now: now) }
        return dueCards(now: now, docIDs: scope)
    }

    /// 오늘 할 일 한눈에. scope 가 있으면 그 문서들 것만 센다 (집중 모드).
    public func todaySnapshot(now: Date = Date(), scope: Set<UUID>? = nil) -> TodaySnapshot {
        let due = dueCards(scope: scope, now: now)
        let dueIDs = Set(due.map(\.id))
        let later = realCards.filter { card in
            guard !card.isSuspended, card.srs.phase != .new, !dueIDs.contains(card.id) else { return false }
            return scope?.contains(card.docID) ?? true
        }
        var pool = realCards
        if let scope { pool = pool.filter { scope.contains($0.docID) } }
        let mistakes = ProblemReview.repeatedMisses(cards: pool, log: reviewLog).count
        let examFolders = scope == nil ? folders : folders.filter { f in
            documents.contains { $0.folderID == f.id && scope?.contains($0.id) == true }
        }
        return TodaySnapshot.make(due: due, later: later, secondsPerCard: secondsPerCard, reviewedToday: reviewedToday,
                                  folders: examFolders, mistakes: mistakes, now: now)
    }
}

// MARK: - 사용자 테스트용 익명 통계

public extension UsageReport {
    /// 지금 라이브러리와 설정으로 만든다 (메인 스레드에서). 무엇이 들어가는지는 UsageReport 참고.
    static func make(store: Store, settings: StudySettings = .shared, appVersion: String, platform: String,
                     now: Date = Date()) -> UsageReport {
        let options = UsageReport.Settings(
            newPerDay: settings.newPerDay, askConfidence: settings.askConfidence, typeAnswers: settings.typeAnswers,
            twoButtons: settings.twoButtons, guidanceAuto: settings.guidanceAuto, coaching: settings.coaching,
            loadBalance: settings.loadBalance, restDays: settings.restDays.count, fsrsAutoFit: settings.fsrsAutoFit,
            assistant: settings.aiChoice.rawValue, reminder: settings.reminderOn)
        return UsageReport.make(library: store.snapshot, profile: settings.profile, settings: options,
                                retention: settings.retention, parameters: Scheduler.parameters,
                                personalizedFSRS: settings.fsrsParameters != nil,
                                appVersion: appVersion, platform: platform, now: now)
    }
}
