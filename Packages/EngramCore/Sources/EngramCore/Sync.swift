import Foundation

// MARK: - iCloud 동기화 규칙 (파일을 다루지 않는 순수한 부분)
//
// 기기마다 자기 파일 하나만 쓴다 (devices/<기기 ID>.json). 그래서 두 기기가 같은 파일을 동시에 고쳐
// 생기는 iCloud 충돌이 없다. 읽을 때는 모든 기기 파일을 모아 기록마다 가장 나중에 바뀐 것을 고른다.
//
// - 문서·폴더·카드: 기록마다 마지막으로 바뀐 때(stamp)를 비교해 나중 것이 이긴다.
//   바뀐 때는 기록 내용의 지문을 저장할 때마다 비교해 알아낸다 (Store 의 고치는 코드를 건드리지 않는다).
// - 지운 기록은 지운 때(tombstone)를 남겨, 다른 기기의 예전 것이 되살아나지 않게 한다.
// - 복습 기록: 모든 기기 것을 합친다 (같은 카드·같은 때·같은 평가는 하나로).
// - 하루 기록(복습 수, 새 카드 수, 읽은 시간): 기기마다 자기가 쌓은 몫을 따로 적고, 보여 줄 때 더한다.
// - 문서 파일 경로·북마크는 기기마다 다르므로 주고받지 않는다.

/// 하루 단위로 쌓이는 수 ("yyyy-MM-dd" → 값)
public struct DayCounters: Codable, Equatable, Sendable {
    public var reviews: [String: Int]
    public var newCards: [String: Int]
    public var seconds: [String: Double]

    public init(reviews: [String: Int] = [:], newCards: [String: Int] = [:], seconds: [String: Double] = [:]) {
        self.reviews = reviews
        self.newCards = newCards
        self.seconds = seconds
    }

    public static func + (a: DayCounters, b: DayCounters) -> DayCounters {
        DayCounters(reviews: a.reviews.merging(b.reviews, uniquingKeysWith: +),
                    newCards: a.newCards.merging(b.newCards, uniquingKeysWith: +),
                    seconds: a.seconds.merging(b.seconds, uniquingKeysWith: +))
    }

    /// a - b (0 보다 작아지면 0, 0 이면 뺀다)
    public static func - (a: DayCounters, b: DayCounters) -> DayCounters {
        func sub<V: Numeric & Comparable>(_ x: [String: V], _ y: [String: V]) -> [String: V] {
            var out: [String: V] = [:]
            for key in Set(x.keys).union(y.keys) {
                let v = (x[key] ?? 0) - (y[key] ?? 0)
                if v > 0 { out[key] = v }
            }
            return out
        }
        return DayCounters(reviews: sub(a.reviews, b.reviews), newCards: sub(a.newCards, b.newCards),
                           seconds: sub(a.seconds, b.seconds))
    }
}

/// 기기 하나가 동기화 폴더에 쓰는 파일
public struct DeviceFile: Codable, Equatable, Sendable {
    /// 1: v0.8. 2: v0.9 — 라이브러리의 복습 기록을 `history`(카드별로 묶은 기록)로 적는다.
    /// 예전 앱은 새 형식 파일을 건너뛴다. 읽으면 기록이 빈 것으로 보이기 때문이다.
    public static let currentFormat = 2

    public var format: Int
    public var deviceID: String
    public var deviceName: String
    public var savedAt: Date
    /// 이 기기가 가진 라이브러리 전체 (다른 기기에서 받은 것도 포함)
    public var library: LibrarySnapshot
    /// 기록 키 → 마지막으로 바뀐 때
    public var stamps: [String: Date]
    /// 기록 키 → 지운 때
    public var tombstones: [String: Date]
    /// 이 기기에서 쌓은 하루 기록
    public var own: DayCounters

    public init(deviceID: String, deviceName: String, savedAt: Date, library: LibrarySnapshot,
                stamps: [String: Date], tombstones: [String: Date], own: DayCounters) {
        self.format = DeviceFile.currentFormat
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.savedAt = savedAt
        self.library = library
        self.stamps = stamps
        self.tombstones = tombstones
        self.own = own
    }
}

/// 이 기기의 동기화 장부 (기기 안에만 둔다)
public struct SyncLedger: Codable, Equatable, Sendable {
    public var deviceID: String
    public var stamps: [String: Date] = [:]
    public var tombstones: [String: Date] = [:]
    /// 기록 키 → 마지막으로 본 내용의 지문
    public var fingerprints: [String: String] = [:]
    /// 다른 기기들이 쌓은 하루 기록 (마지막으로 합칠 때 본 것)
    public var others: [String: DayCounters] = [:]
    /// 문서 ID → PDF 파일을 마지막으로 맞췄을 때의 상태
    public var pdfs: [UUID: PDFSyncState] = [:]
    /// 마지막으로 쓴 기기 파일의 지문 (같은 내용이면 다시 쓰지 않는다)
    public var lastWritten: String?

    public init(deviceID: String) {
        self.deviceID = deviceID
    }

    /// 다른 기기 몫을 모두 더한 것
    public var othersTotal: DayCounters {
        others.values.reduce(DayCounters(), +)
    }

    /// 지운 지 오래된 표시는 버린다 (모든 기기가 이미 받았다고 본다)
    public static let tombstoneLifetime: TimeInterval = 180 * 86_400

    /// 저장할 때마다 부른다: 내용이 바뀐 기록은 지금 바뀐 것으로, 없어진 기록은 지운 것으로 적는다.
    /// 바뀐 게 있으면 true.
    @discardableResult
    public mutating func observe(_ snapshot: LibrarySnapshot, now: Date) -> Bool {
        var changed = false
        var seen = Set<String>()
        for (key, print) in SyncKeys.fingerprints(of: SyncMerge.shareable(snapshot)) {
            seen.insert(key)
            if fingerprints[key] != print {
                fingerprints[key] = print
                stamps[key] = now
                tombstones[key] = nil
                changed = true
            }
        }
        for key in Array(fingerprints.keys) where !seen.contains(key) {
            fingerprints[key] = nil
            stamps[key] = nil
            tombstones[key] = now
            changed = true
        }
        for (key, date) in tombstones where now.timeIntervalSince(date) > SyncLedger.tombstoneLifetime {
            tombstones[key] = nil
        }
        return changed
    }
}

/// PDF 파일을 마지막으로 맞췄을 때 양쪽 파일의 수정 시각
public struct PDFSyncState: Codable, Equatable, Sendable {
    public var local: Date?
    public var remote: Date?

    public init(local: Date?, remote: Date?) {
        self.local = local
        self.remote = remote
    }
}

public enum PDFSyncAction: Equatable, Sendable {
    case none
    /// 이 기기 파일을 iCloud 로
    case upload
    /// iCloud 파일을 이 기기로
    case download
    /// 양쪽 다 고쳤다 — 나중 것을 쓰고 다른 쪽은 백업
    case conflict
}

public enum PDFSync {
    /// 파일 시각은 파일 시스템마다 정밀도가 달라서 1초 안쪽은 같은 것으로 본다
    static func same(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x.timeIntervalSince(y)) < 1
        default: return false
        }
    }

    public static func plan(local: Date?, remote: Date?, last: PDFSyncState?) -> PDFSyncAction {
        switch (local, remote) {
        case (nil, nil): return .none
        case (.some, nil): return .upload
        case (nil, .some): return .download
        case let (l?, r?):
            guard let last else {
                // 처음 맞춰 보는 파일: 시각이 같으면 그대로, 다르면 나중 것
                if same(l, r) { return .none }
                return l > r ? .upload : .download
            }
            let localChanged = !same(l, last.local)
            let remoteChanged = !same(r, last.remote)
            switch (localChanged, remoteChanged) {
            case (true, true): return .conflict
            case (true, false): return .upload
            case (false, true): return .download
            case (false, false): return .none
            }
        }
    }
}

/// 기록 키와 지문
public enum SyncKeys {
    public static func document(_ id: UUID) -> String { "doc:" + id.uuidString }
    public static func folder(_ id: UUID) -> String { "folder:" + id.uuidString }
    public static func card(_ id: UUID) -> String { "card:" + id.uuidString }

    /// 문서 기록에서 기기마다 다른 부분(파일 경로, 북마크)을 뺀 것
    public static func shared(_ doc: DocumentRecord) -> DocumentRecord {
        var d = doc
        d.path = ""
        d.bookmark = nil
        return d
    }

    public static func fingerprints(of snapshot: LibrarySnapshot) -> [(String, String)] {
        var out: [(String, String)] = []
        out.reserveCapacity(snapshot.documents.count + snapshot.cards.count + (snapshot.folders?.count ?? 0))
        for d in snapshot.documents { out.append((document(d.id), fingerprint(shared(d)))) }
        for f in snapshot.folders ?? [] { out.append((folder(f.id), fingerprint(f))) }
        for c in snapshot.cards { out.append((card(c.id), fingerprint(c))) }
        return out
    }

    /// 내용이 같으면 늘 같은 값 (키를 정렬해 JSON 으로 만든 뒤 FNV-1a 64비트)
    public static func fingerprint<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return "" }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16) + ":" + String(data.count)
    }
}

/// 합친 결과
public struct SyncMergeResult: Sendable {
    public var library: LibrarySnapshot
    public var ledger: SyncLedger
    /// 이 기기 라이브러리가 바뀌었는지 (화면을 새로 그리고 저장해야 하는지)
    public var changed: Bool
    /// 다른 기기에서 새로 받은 문서 (PDF 를 받아 와야 한다)
    public var arrivedDocuments: [UUID]
}

public enum SyncMerge {
    /// 이 기기 라이브러리와 다른 기기 파일들을 합친다.
    /// local 은 방금 저장한 상태여야 한다 (먼저 ledger.observe 로 이 기기의 변화를 적어 둔다).
    public static func merge(local: LibrarySnapshot, ledger: SyncLedger, remotes: [DeviceFile],
                             reviewLogLimit: Int? = nil,
                             retention: Double = FSRS.defaultRetention) -> SyncMergeResult {
        var ledger = ledger
        let others = remotes.filter { $0.deviceID != ledger.deviceID && $0.format <= DeviceFile.currentFormat }
            .sorted { $0.deviceID < $1.deviceID }

        // 지운 표시: 가장 나중 것
        for remote in others {
            for (key, date) in remote.tombstones where (ledger.tombstones[key] ?? .distantPast) < date {
                ledger.tombstones[key] = date
            }
        }

        var arrived: [UUID] = []
        func pick<T>(_ localItems: [T], remoteItems: (DeviceFile) -> [T], id: (T) -> UUID, key: (UUID) -> String,
                     fingerprint: (T) -> String, adopt: (T, T?) -> T, isDocument: Bool = false) -> [T] {
            var result: [UUID: T] = [:]
            var order: [UUID] = []
            var stampOf: [UUID: Date] = [:]
            for item in localItems {
                let i = id(item)
                result[i] = item
                order.append(i)
                stampOf[i] = ledger.stamps[key(i)] ?? .distantPast
            }
            for remote in others {
                for item in remoteItems(remote) {
                    let i = id(item)
                    let stamp = remote.stamps[key(i)] ?? .distantPast
                    if let current = stampOf[i], current >= stamp { continue }
                    let merged = adopt(item, result[i])
                    if result[i] == nil {
                        order.append(i)
                        if isDocument { arrived.append(i) }
                    }
                    result[i] = merged
                    stampOf[i] = stamp
                    ledger.stamps[key(i)] = stamp
                    // 받은 내용을 이 기기가 본 것으로 적어 둔다 (다음 저장 때 이 기기가 고친 것으로 오해하지 않게)
                    ledger.fingerprints[key(i)] = fingerprint(merged)
                }
            }
            // 지운 뒤에 고친 적이 없으면 지운다
            var out: [T] = []
            for i in order {
                guard let item = result[i] else { continue }
                if let gone = ledger.tombstones[key(i)], gone >= (stampOf[i] ?? .distantPast) {
                    ledger.fingerprints[key(i)] = nil
                    ledger.stamps[key(i)] = nil
                    arrived.removeAll { $0 == i }
                    continue
                }
                out.append(item)
            }
            return out
        }

        let documents = pick(local.documents, remoteItems: { $0.library.documents }, id: \.id,
                             key: SyncKeys.document, fingerprint: { SyncKeys.fingerprint(SyncKeys.shared($0)) },
                             adopt: { incoming, existing in
            // 경로·북마크는 이 기기 것을 쓴다. 처음 받은 문서는 경로가 없다 (앱이 iCloud 의 PDF 를 찾아 쓴다).
            var d = incoming
            d.path = existing?.path ?? ""
            d.bookmark = existing?.bookmark
            return d
        }, isDocument: true)
        let folders = pick(local.folders ?? [], remoteItems: { $0.library.folders ?? [] }, id: \.id,
                           key: SyncKeys.folder, fingerprint: { SyncKeys.fingerprint($0) }, adopt: { incoming, _ in incoming })
        let docIDs = Set(documents.map(\.id))
        var cards = pick(local.cards, remoteItems: { $0.library.cards }, id: \.id,
                         key: SyncKeys.card, fingerprint: { SyncKeys.fingerprint($0) }, adopt: { incoming, _ in incoming })
            .filter { docIDs.contains($0.docID) }

        // 복습 기록은 모두 합친다
        var log = local.reviewLog ?? []
        var seen = Set(log.map(eventKey))
        for remote in others {
            for event in remote.library.reviewLog ?? [] where seen.insert(eventKey(event)).inserted {
                log.append(event)
            }
        }
        log.sort { $0.date < $1.date }
        // 기록은 지우지 않는다 (형식 3). 테스트에서만 한도를 줄 수 있다.
        if let limit = reviewLogLimit, log.count > limit { log.removeFirst(log.count - limit) }

        // 나중에 고친 카드만 남기면 다른 기기에서 한 복습이 일정에서 빠진다. 합친 기록으로 일정을 다시 푼다.
        // 두 기기가 같은 카드·같은 기록으로 같은 답을 내니, 다시 푼 것은 이 기기가 고친 것으로 치지 않는다.
        let byCard = Dictionary(grouping: log, by: \.cardID)
        for i in cards.indices {
            guard let events = byCard[cards[i].id] else { continue }
            let replayed = ScheduleReplay.reconcile(cards[i], events: events, retention: retention)
            guard replayed != cards[i] else { continue }
            cards[i] = replayed
            ledger.fingerprints[SyncKeys.card(replayed.id)] = SyncKeys.fingerprint(replayed)
        }

        // 다음 복습 예상은 고치지 않으니 모두 합친다
        var predictions = local.predictions ?? []
        var known = Set(predictions.map(\.id))
        for remote in others {
            for p in remote.library.predictions ?? [] where known.insert(p.id).inserted {
                predictions.append(p)
            }
        }
        predictions = predictions.filter { docIDs.contains($0.docID) }.sorted { $0.date < $1.date }

        // 하루 기록: 이 기기 몫 = 지금 값 - 지난번에 받은 다른 기기 몫. 다른 기기 몫을 새로 받아 더한다.
        let current = DayCounters(reviews: local.activity, newCards: local.newIntroduced ?? [:],
                                  seconds: local.studySeconds ?? [:])
        let own = current - ledger.othersTotal
        for remote in others { ledger.others[remote.deviceID] = remote.own }
        let total = own + ledger.othersTotal

        var library = local
        library.documents = documents
        library.folders = (local.folders == nil && folders.isEmpty) ? nil : folders
        library.cards = cards
        library.reviewLog = (local.reviewLog == nil && log.isEmpty) ? nil : log
        library.activity = total.reviews
        library.newIntroduced = (local.newIntroduced == nil && total.newCards.isEmpty) ? nil : total.newCards
        library.studySeconds = (local.studySeconds == nil && total.seconds.isEmpty) ? nil : total.seconds
        library.predictions = (local.predictions == nil && predictions.isEmpty) ? nil : predictions

        return SyncMergeResult(library: library, ledger: ledger, changed: library != local, arrivedDocuments: arrived)
    }

    /// 다른 기기와 주고받는 부분: 튜토리얼 연습 문서와 그 카드는 기기마다 따로 둔다
    public static func shareable(_ library: LibrarySnapshot) -> LibrarySnapshot {
        let practice = Set(library.documents.filter(\.practice).map(\.id))
        guard !practice.isEmpty else { return library }
        var out = library
        out.documents.removeAll { practice.contains($0.id) }
        out.cards.removeAll { practice.contains($0.docID) }
        out.reviewLog = library.reviewLog?.filter { !practice.contains($0.docID) }
        out.predictions = library.predictions?.filter { !practice.contains($0.docID) }
        return out
    }

    /// 이 기기에서 쌓은 하루 기록 (기기 파일에 적는다)
    public static func ownCounters(of library: LibrarySnapshot, ledger: SyncLedger) -> DayCounters {
        DayCounters(reviews: library.activity, newCards: library.newIntroduced ?? [:],
                    seconds: library.studySeconds ?? [:]) - ledger.othersTotal
    }

    static func eventKey(_ e: ReviewEvent) -> String {
        "\(e.cardID.uuidString)|\(Int((e.date.timeIntervalSince1970 * 1000).rounded()))|\(e.rating)"
    }
}
