import Foundation
import EngramCore

/// 내 복습 기록으로 FSRS 를 다시 맞추는 일 (맥·iPad 같이 쓴다).
/// 기록을 메인 스레드에서 복사해 두고 계산은 뒤에서 한 다음, 결과만 메인에서 설정에 넣는다.
public final class FSRSTuning: ObservableObject {
    public static let shared = FSRSTuning()

    public enum Outcome: Equatable {
        /// 저절로 맞출 때가 아니다
        case notDue
        /// 기록이 모자란다 (지금 잴 수 있는 복습 수)
        case needMore(Int)
        /// 맞췄다 (record.applied 면 새 값을 쓰기 시작했다)
        case fitted(FSRSFitRecord)
    }

    @Published public private(set) var running = false

    /// 저절로 맞출 때가 됐거나 force 면 다시 맞춘다. 새 값이 지금 값보다 내 기록을 잘 맞힐 때만 바꾼다.
    @MainActor
    @discardableResult
    public func refit(store: Store = .shared, settings: StudySettings = .shared, force: Bool = false) async -> Outcome {
        guard !running else { return .notDue }
        if !force && !settings.fsrsAutoFit { return .notDue }
        let cards = store.cards
        let log = store.reviewLog
        let current = settings.fsrsParameters ?? FSRS.defaultParameters
        let last = settings.fsrsFit
        let now = Date()
        running = true
        defer { running = false }

        let work = Task.detached(priority: .utility) { () -> (Int, FSRSOptimizer.Result?, Bool) in
            let histories = FSRSOptimizer.histories(cards: cards, log: log)
            let reviews = FSRSOptimizer.countedReviews(histories)
            guard force || FSRSOptimizer.shouldRefit(last: last, reviews: reviews, now: now) else {
                return (reviews, nil, false)
            }
            return (reviews, FSRSOptimizer.fit(histories, current: current), true)
        }
        let (reviews, result, attempted) = await work.value
        guard attempted else { return .notDue }
        guard let result else { return .needMore(reviews) }

        let record = FSRSFitRecord(date: now, reviews: result.reviews, lossBefore: result.lossBefore,
                                   lossAfter: result.lossAfter, applied: result.improved)
        if result.improved { settings.fsrsParameters = result.parameters }
        settings.fsrsFit = record
        return .fitted(record)
    }

    /// 기본 매개변수로 돌아간다 (맞춘 기록은 지운다)
    @MainActor
    public func reset(settings: StudySettings = .shared) {
        settings.fsrsParameters = nil
        settings.fsrsFit = nil
    }
}
