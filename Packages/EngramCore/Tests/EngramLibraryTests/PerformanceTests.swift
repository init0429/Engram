import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import EngramCore
@testable import EngramLibrary

/// 1.0 성능 기준: 문서 200개, 카드 2만 장, 복습 기록 10만 건.
/// 앱과 같은 최적화 빌드에서만 잰다 (디버그 빌드는 몇 배 느려서 기준이 뜻이 없다): `scripts/perf.sh`.
/// 기준 시간은 느린 CI 기계에서도 넘지 않게 개발 맥에서 잰 값의 몇 배로 잡았다. 걸린 시간은 출력해 둔다.
@Suite("성능 기준 (카드 2만, 기록 10만)", .serialized,
       .enabled(if: perfOptimizedBuild, "최적화 빌드에서만: scripts/perf.sh"))
struct PerformanceTests {
    /// 늘 같은 큰 라이브러리 (한 번만 만든다)
    static let big = BigLibrary.make()

    private func measure(_ name: String, limit seconds: Double, _ body: () throws -> Void) rethrows {
        let clock = ContinuousClock()
        let start = clock.now
        try body()
        let elapsed = clock.now - start
        let s = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print("⏱ \(name): \(String(format: "%.3f", s))초 (기준 \(seconds)초)")
        #expect(s < seconds, "\(name) 이 \(s)초 걸렸어요")
    }

    @Test("만든 라이브러리가 기준 크기다")
    func size() {
        let snap = Self.big
        #expect(snap.cards.count == BigLibrary.cardCount)
        #expect((snap.reviewLog ?? []).count >= BigLibrary.minimumEvents)
        #expect(snap.documents.count == BigLibrary.documentCount)
    }

    @Test("저장하고 다시 열기")
    func saveAndLoad() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        store.replaceLibrary(with: Self.big)
        measure("저장 (library.json)", limit: 6) { store.saveNow() }
        let size = (try? FileManager.default.attributesOfItem(atPath: store.libraryFileURL.path)[.size] as? Int) ?? 0
        print("   library.json \(size / 1024)KB")
        var reopened: Store?
        measure("열기 (library.json)", limit: 8) { reopened = Store(directory: dir) }
        #expect(reopened?.cards.count == BigLibrary.cardCount)
        #expect(reopened?.reviewLog.count == store.reviewLog.count)
    }

    @Test("오늘 복습할 카드와 순서")
    func dueAndQueue() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        store.replaceLibrary(with: Self.big)
        let now = BigLibrary.now
        var due: [Card] = []
        measure("기한이 된 카드 고르기", limit: 1) { due = store.dueCards(now: now) }
        #expect(!due.isEmpty)
        let docs = store.documents
        let folders = store.folders
        measure("복습 순서 만들기", limit: 1) {
            var rng = SystemRandomNumberGenerator()
            let rank = ReviewQueue.documentRank(folders: folders, documents: docs)
            _ = ReviewQueue.build(due, subject: { _ in nil }, order: .shuffled, rank: rank, using: &rng)
        }
        measure("오늘 요약 (위젯)", limit: 1.5) { _ = store.todaySnapshot(now: now) }
        measure("앞으로 30일 예정", limit: 1) { _ = store.forecast(days: 30, now: now) }
        measure("연속 학습", limit: 1) { _ = store.streakInfo(now: now) }
    }

    @Test("통계와 틀린 문제")
    func stats() throws {
        let snap = Self.big
        let cards = snap.cards, log = snap.reviewLog ?? []
        measure("두 번 이상 틀린 문제", limit: 1) {
            _ = ProblemReview.repeatedMisses(cards: cards, log: log)
        }
        measure("실제 기억률", limit: 4) {
            _ = StudyStats.retention(cards: cards, log: log, parameters: FSRS.defaultParameters)
        }
        measure("확신도 보정", limit: 1) { _ = StudyStats.calibration(log: log) }
    }

    @Test("동기화 합치기")
    func syncMerge() throws {
        let snap = Self.big
        var ledger = SyncLedger(deviceID: "A")
        for (key, _) in SyncKeys.fingerprints(of: snap) { ledger.stamps[key] = BigLibrary.now }
        // 다른 기기: 같은 라이브러리에서 카드 500장을 더 복습했다
        var other = snap
        var log = other.reviewLog ?? []
        for i in 0..<500 {
            var card = other.cards[i * 7]
            let date = BigLibrary.now.addingTimeInterval(Double(i))
            card.srs = Scheduler.schedule(card.srs, .good, now: date, retention: FSRS.defaultRetention)
            other.cards[i * 7] = card
            log.append(ReviewEvent(cardID: card.id, docID: card.docID, date: date, rating: Rating.good.rawValue,
                                   seconds: 5, kind: .review))
        }
        other.reviewLog = log
        var stamps = ledger.stamps
        for i in 0..<500 { stamps[SyncKeys.card(other.cards[i * 7].id)] = BigLibrary.now.addingTimeInterval(60) }
        let remote = DeviceFile(deviceID: "B", deviceName: "iPad", savedAt: BigLibrary.now, library: other,
                                stamps: stamps, tombstones: [:], own: DayCounters())
        var result: SyncMergeResult?
        measure("두 기기 라이브러리 합치기", limit: 8) {
            result = SyncMerge.merge(local: snap, ledger: ledger, remotes: [remote])
        }
        #expect(result?.library.cards.count == snap.cards.count)
        #expect((result?.library.reviewLog ?? []).count == log.count)
    }

    @Test("내 기록으로 FSRS 맞추기")
    func fsrsFit() throws {
        let snap = Self.big
        var histories: [[FSRSOptimizer.Review]] = []
        measure("복습 기록 모으기", limit: 2) {
            histories = FSRSOptimizer.histories(cards: snap.cards, log: snap.reviewLog ?? [])
        }
        measure("매개변수 맞추기", limit: 60) { _ = FSRSOptimizer.fit(histories) }
    }

    @Test("1,000쪽 PDF: 열기, 칠한 곳 2,000개, 저장, 찾기, 가리기, 카드 후보")
    func bigPDF() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // 쪽마다 항목 7개쯤: 7,200개면 1,000쪽을 넘는다 (Anki 덱을 가져올 때 만드는 PDF 와 같은 방식)
        let sentence = "광합성은 엽록체에서 빛에너지를 이용해 이산화탄소와 물로 포도당을 만드는 과정이다. "
        let entries = (0..<7_200).map { i in
            (title: "단원 \(i / 30 + 1) · 개념 \(i)", detail: String(repeating: sentence, count: 6) + "핵심어 \(i % 211)")
        }
        var made: DeckPDF.Result?
        measure("1,000쪽 PDF 만들기 (Anki 덱 7,200항목)", limit: 40) {
            made = DeckPDF.make(title: "큰 문서", entries: entries)
        }
        let pdf = try #require(made)
        print("   \(pdf.pageCount)쪽, \(pdf.data.count / 1024)KB")
        #expect(pdf.pageCount >= 1_000)
        let url = dir.appendingPathComponent("big.pdf")
        try pdf.data.write(to: url)

        var doc: PDFDocument?
        measure("PDF 열기", limit: 3) { doc = PDFDocument(url: url) }
        let document = try #require(doc)

        // 쪽마다 두 군데씩 칠한다 (2,000개)
        var ids: [UUID] = []
        measure("칠하기 2,000번", limit: 20) {
            for i in 0..<min(document.pageCount, 1_000) {
                guard let page = document.page(at: i), let text = page.string as NSString? else { continue }
                for word in ["엽록체", "포도당"] {
                    let r = text.range(of: word)
                    guard r.location != NSNotFound, let sel = page.selection(for: r) else { continue }
                    let id = UUID()
                    for item in PDFHighlights.annotations(for: sel, mark: .key, id: id).items {
                        item.page.addAnnotation(item.annotation)
                    }
                    ids.append(id)
                }
            }
        }
        #expect(ids.count >= 1_900)
        let saved = dir.appendingPathComponent("saved.pdf")
        measure("칠한 PDF 저장", limit: 20) { _ = document.write(to: saved) }
        var reopened: PDFDocument?
        measure("칠한 PDF 다시 열기", limit: 3) { reopened = PDFDocument(url: saved) }
        let again = try #require(reopened)
        var found: [PDFHighlights.Placed] = []
        measure("문서 전체에서 칠한 곳 하나 찾기", limit: 10) {
            found = PDFHighlights.annotations(withID: ids[ids.count / 2], in: again)
        }
        #expect(!found.isEmpty)
        // 리더는 칠할 때마다 문서 전체 주석을 다시 훑는다 (색인·질문 칩). 두 번째부터는 쪽을 이미 읽어 둔 상태.
        measure("문서 전체 주석 다시 훑기 (칠할 때마다)", limit: 1) {
            found = PDFHighlights.annotations(withID: ids[0], in: again)
        }
        let masks = RecallMasks()
        measure("가리기 모드: 문서 전체 덮기", limit: 10) { masks.cover(again) }
        var pages: [TermSuggester.PageText] = []
        measure("쪽 글자와 굵은 글씨 읽기 (800쪽)", limit: 30) { pages = PageTextExtractor.pages(again) }
        #expect(pages.count == PageTextExtractor.maxPages)
        measure("규칙으로 카드 후보 찾기 (800쪽)", limit: 30) { _ = TermSuggester.suggest(pages: pages) }
    }

    @Test("전체 백업 (PDF 없이)")
    func backup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir.appendingPathComponent("lib"))
        store.replaceLibrary(with: Self.big)
        let zip = dir.appendingPathComponent("backup.zip")
        try measure("백업 ZIP 만들기", limit: 10) {
            _ = try LibraryBackup.write(store, to: zip, appVersion: "test")
        }
        try measure("백업 살펴보기", limit: 8) { _ = try LibraryBackup.inspect(zip) }
    }
}

#if DEBUG
let perfOptimizedBuild = false
#else
let perfOptimizedBuild = true
#endif

/// 성능 테스트용 큰 라이브러리
enum BigLibrary {
    static let documentCount = 200
    static let cardCount = 20_000
    static let minimumEvents = 100_000
    /// 기준 시각: 2026-09-01 09:00 UTC
    static let now = Date(timeIntervalSince1970: 1_788_253_200)

    static func make() -> LibrarySnapshot {
        var rng = PerfRandom(seed: 42)
        let start = now.addingTimeInterval(-365 * 86_400)
        var folders: [Folder] = []
        for i in 0..<20 {
            let exam: Date? = i % 4 == 0 ? now.addingTimeInterval(Double(i + 2) * 86_400) : nil
            folders.append(Folder(id: UUID(), name: "과목 \(i)", colorIndex: i % Folder.paletteCount,
                                  examDate: exam, createdAt: start))
        }
        var documents: [DocumentRecord] = []
        for i in 0..<documentCount {
            var d = DocumentRecord(id: UUID(), title: "문서 \(i)", path: "/tmp/engram-perf/\(i).pdf", pageCount: 300,
                                   addedAt: start)
            d.folderID = folders[i % folders.count].id
            documents.append(d)
        }
        var cards: [Card] = []
        var log: [ReviewEvent] = []
        cards.reserveCapacity(cardCount)
        log.reserveCapacity(minimumEvents + 20_000)
        var activity: [String: Int] = [:]
        for i in 0..<cardCount {
            let doc = documents[i % documentCount]
            let created = start.addingTimeInterval(Double(i) / Double(cardCount) * 300 * 86_400)
            let roll = Int.random(in: 0..<100, using: &rng)
            let kind: CardKind = roll < 70 ? .cloze : roll < 85 ? .question : .occlusion
            var card = Card(id: UUID(), docID: doc.id, page: i % 300, kind: kind, mark: .key,
                            prompt: "카드 \(i)의 문장에서 핵심 낱말 \(i % 97)을 떠올린다", answer: "낱말 \(i % 97)",
                            rect: kind == .occlusion ? CGRect(x: 40, y: 100, width: 120, height: 30) : nil,
                            createdAt: created)
            if roll >= 95 {
                card.problem = ProblemSpec(answerKind: .choice, choices: [1 + i % 5])
            }
            // 만든 뒤로 일정대로 복습했다고 치고 기록을 쌓는다 (평균 6번쯤)
            var date = created.addingTimeInterval(3600)
            let neverStarted = Int.random(in: 0..<100, using: &rng) < 8
            while !neverStarted, date < now {
                let r = Int.random(in: 0..<100, using: &rng)
                let rating: Rating = r < 12 ? .again : r < 17 ? .hard : r < 95 ? .good : .easy
                card.srs = Scheduler.schedule(card.srs, rating, now: date, retention: FSRS.defaultRetention)
                log.append(ReviewEvent(cardID: card.id, docID: card.docID, date: date, rating: rating.rawValue,
                                       seconds: Double(Int.random(in: 3...25, using: &rng)), kind: .review,
                                       confidence: r % 3 == 0 ? .sure : nil))
                activity[Store.dayKey(date), default: 0] += 1
                // 일정보다 조금 늦게 복습하기도 한다
                date = card.srs.due.addingTimeInterval(Double(Int.random(in: 0...2, using: &rng)) * 86_400)
            }
            cards.append(card)
        }
        // 최소 기록 수를 채운다: 몇 장은 몰아보기로 더 본다 (일정은 바꾸지 않는다)
        var k = 0
        while log.count < minimumEvents {
            let card = cards[k % cardCount]
            log.append(ReviewEvent(cardID: card.id, docID: card.docID,
                                   date: now.addingTimeInterval(-Double(k % 300) * 3600), rating: Rating.good.rawValue,
                                   seconds: 4, kind: .cram))
            k += 1
        }
        log.sort { $0.date < $1.date }
        return LibrarySnapshot(documents: documents, cards: cards, activity: activity, newIntroduced: [:],
                               folders: folders, reviewLog: log, studySeconds: [:])
    }
}

struct PerfRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
