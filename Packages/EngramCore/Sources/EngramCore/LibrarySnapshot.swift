import Foundation

/// library.json 한 파일에 들어가는 전부. 맥과 iPad 가 같은 형식으로 읽고 쓴다.
public struct LibrarySnapshot: Codable, Equatable, Sendable {
    /// 저장 형식 버전.
    /// 1 (또는 없음): v0.7.1 까지. FSRS-4.5 기억 상태.
    /// 2: v0.8. FSRS-6 기억 상태, 익히는 단계(step).
    public static let currentFormat = 2

    public var formatVersion: Int?
    public var documents: [DocumentRecord]
    public var cards: [Card]
    public var activity: [String: Int]
    public var newIntroduced: [String: Int]?
    public var folders: [Folder]?
    public var reviewLog: [ReviewEvent]?
    public var studySeconds: [String: Double]?

    public init(formatVersion: Int? = LibrarySnapshot.currentFormat, documents: [DocumentRecord] = [],
                cards: [Card] = [], activity: [String: Int] = [:], newIntroduced: [String: Int]? = nil,
                folders: [Folder]? = nil, reviewLog: [ReviewEvent]? = nil, studySeconds: [String: Double]? = nil) {
        self.formatVersion = formatVersion
        self.documents = documents
        self.cards = cards
        self.activity = activity
        self.newIntroduced = newIntroduced
        self.folders = folders
        self.reviewLog = reviewLog
        self.studySeconds = studySeconds
    }

    public var format: Int { formatVersion ?? 1 }

    /// 이 앱보다 새 버전이 쓴 파일 — 읽기만 하고 덮어쓰지 않는다
    public var isFromNewerApp: Bool { format > LibrarySnapshot.currentFormat }

    public var needsMigration: Bool { format < LibrarySnapshot.currentFormat }

    /// 예전 형식이면 지금 형식으로 바꾼다. 무엇을 했는지 돌려준다.
    @discardableResult
    public mutating func migrate(retention: Double = FSRS.defaultRetention) -> MigrationReport {
        var report = MigrationReport(from: format)
        guard needsMigration else { return report }
        if format < 2 {
            let result = CardMigration.toFSRS6(cards: cards, log: reviewLog ?? [], retention: retention)
            cards = result.cards
            report.recomputed = result.recomputed
            report.kept = result.kept
        }
        formatVersion = LibrarySnapshot.currentFormat
        return report
    }
}

/// 마이그레이션 결과 (로그와 테스트용)
public struct MigrationReport: Equatable, Sendable {
    public var from: Int
    /// 복습 기록으로 FSRS-6 기억 상태를 다시 계산한 카드 수
    public var recomputed = 0
    /// 기록이 모자라 예전 기억 상태를 그대로 옮긴 카드 수
    public var kept = 0

    public init(from: Int) { self.from = from }
}
