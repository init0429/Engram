import Foundation

/// library.json 한 파일에 들어가는 전부. 맥과 iPad 가 같은 형식으로 읽고 쓴다.
public struct LibrarySnapshot: Codable, Equatable, Sendable {
    /// 저장 형식 버전.
    /// 1 (또는 없음): v0.7.1 까지. FSRS-4.5 기억 상태.
    /// 2: v0.8. FSRS-6 기억 상태, 익히는 단계(step).
    /// 3: v0.9. 복습 기록을 카드별로 묶어 짧게 적는다 (`history`). 기록을 더는 지우지 않고, 종류·확신도를 남긴다.
    public static let currentFormat = 3

    public var formatVersion: Int?
    public var documents: [DocumentRecord]
    public var cards: [Card]
    public var activity: [String: Int]
    public var newIntroduced: [String: Int]?
    public var folders: [Folder]?
    public var reviewLog: [ReviewEvent]?
    public var studySeconds: [String: Double]?
    /// 읽기를 마칠 때 적어 둔 다음 복습 예상 (v0.10)
    public var predictions: [RecallPrediction]?

    public init(formatVersion: Int? = LibrarySnapshot.currentFormat, documents: [DocumentRecord] = [],
                cards: [Card] = [], activity: [String: Int] = [:], newIntroduced: [String: Int]? = nil,
                folders: [Folder]? = nil, reviewLog: [ReviewEvent]? = nil, studySeconds: [String: Double]? = nil,
                predictions: [RecallPrediction]? = nil) {
        self.formatVersion = formatVersion
        self.documents = documents
        self.cards = cards
        self.activity = activity
        self.newIntroduced = newIntroduced
        self.folders = folders
        self.reviewLog = reviewLog
        self.studySeconds = studySeconds
        self.predictions = predictions
    }

    public var format: Int { formatVersion ?? 1 }

    enum CodingKeys: String, CodingKey {
        case formatVersion, documents, cards, activity, newIntroduced, folders, reviewLog, history, studySeconds, predictions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion)
        documents = try c.decode([DocumentRecord].self, forKey: .documents)
        cards = try c.decode([Card].self, forKey: .cards)
        activity = try c.decode([String: Int].self, forKey: .activity)
        newIntroduced = try c.decodeIfPresent([String: Int].self, forKey: .newIntroduced)
        folders = try c.decodeIfPresent([Folder].self, forKey: .folders)
        studySeconds = try c.decodeIfPresent([String: Double].self, forKey: .studySeconds)
        predictions = try c.decodeIfPresent([RecallPrediction].self, forKey: .predictions)
        // 형식 3 은 카드별로 묶은 history, 그 전은 reviewLog
        if let packed = try c.decodeIfPresent(ReviewHistory.self, forKey: .history) {
            reviewLog = packed.events
        } else {
            reviewLog = try c.decodeIfPresent([ReviewEvent].self, forKey: .reviewLog)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(formatVersion, forKey: .formatVersion)
        try c.encode(documents, forKey: .documents)
        try c.encode(cards, forKey: .cards)
        try c.encode(activity, forKey: .activity)
        try c.encodeIfPresent(newIntroduced, forKey: .newIntroduced)
        try c.encodeIfPresent(folders, forKey: .folders)
        try c.encodeIfPresent(studySeconds, forKey: .studySeconds)
        try c.encodeIfPresent(predictions, forKey: .predictions)
        if let reviewLog {
            if format >= 3 {
                try c.encode(ReviewHistory(events: reviewLog), forKey: .history)
            } else {
                try c.encode(reviewLog, forKey: .reviewLog)
            }
        }
    }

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
        // 2 → 3: 기록은 읽을 때 이미 풀려 있고, 저장할 때 카드별로 묶인다. 따로 바꿀 것은 없다.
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
