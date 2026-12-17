import Foundation
import EngramCore
import PDFKit

/// 라이브러리·카드·학습 기록을 ~/Library/Application Support/Engram/library.json 에 저장한다.
/// 필기(주석) 자체는 PDF 파일 안에 저장되므로 다른 PDF 앱에서도 보인다.
public final class Store: ObservableObject {
    public static let shared = Store()

    @Published public private(set) var documents: [DocumentRecord] = [] {
        didSet { refreshPractice() }
    }
    @Published public private(set) var cards: [Card] = []
    @Published public private(set) var folders: [Folder] = []
    /// 카드를 풀 때마다 쌓이는 기록 (최근 것만 보관)
    @Published public private(set) var reviewLog: [ReviewEvent] = []
    /// "yyyy-MM-dd" → 그날 문서를 읽은 시간(초)
    @Published public private(set) var studySeconds: [String: Double] = [:]
    /// 읽기를 마칠 때 적어 둔 다음 복습 예상
    @Published public private(set) var predictions: [RecallPrediction] = []
    /// 튜토리얼 연습 문서들
    private(set) var practiceIDs: Set<UUID> = []

    /// "yyyy-MM-dd" → 그날 복습한 카드 수
    @Published public private(set) var activity: [String: Int] = [:]
    /// "yyyy-MM-dd" → 그날 처음 시작한 새 카드 수 (하루 한도용)
    @Published public private(set) var newIntroduced: [String: Int] = [:]

    private let fileURL: URL
    private var saveWork: DispatchWorkItem?
    /// library.json 이 있는 폴더 (맥: ~/Library/Application Support/Engram)
    public let directory: URL
    /// 저장한 뒤에 부른다 (iCloud 동기화가 기기 파일을 새로 쓰게)
    public var onSave: (() -> Void)?
    /// 문서 파일을 이 기기에서 못 찾을 때 대신 쓸 곳 (iPad: iCloud 에 있는 PDF)
    public var pdfFallback: ((DocumentRecord) -> URL?)?

    /// 이 앱보다 새 버전이 쓴 파일이면 덮어쓰지 않는다 (새 앱의 데이터를 잃지 않게)
    private(set) var readOnly = false

    /// directory 를 주면 그 폴더에 저장한다 (테스트용). 없으면 Application Support/Engram.
    public init(directory: URL? = nil) {
        let base = directory ?? Store.defaultDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.directory = base
        fileURL = base.appendingPathComponent("library.json")
        load()
    }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Engram", isDirectory: true)
    }

    // MARK: 저장

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            var snap = try JSONDecoder().decode(LibrarySnapshot.self, from: data)
            var migrated = false
            if snap.isFromNewerApp {
                readOnly = true
                NSLog("Engram: library.json 이 더 새 버전(형식 \(snap.format))에서 저장돼서 읽기만 해요")
            } else if snap.needsMigration {
                // 바꾸기 전 파일을 남겨 둔다 (처음 한 번만)
                let backup = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("library-format\(snap.format)-backup.json")
                if !FileManager.default.fileExists(atPath: backup.path) {
                    try? FileManager.default.copyItem(at: fileURL, to: backup)
                }
                let report = snap.migrate(retention: StudySettings.shared.retention)
                NSLog("Engram: 저장 형식 \(report.from) → \(LibrarySnapshot.currentFormat), 기억 상태 다시 계산 \(report.recomputed)장, 그대로 옮김 \(report.kept)장")
                migrated = true
            }
            if !readOnly {
                // 예전에 처음부터 다시 한 카드: 동기화가 지난 복습을 다시 풀지 않게 기준을 적는다
                let base = ScheduleReplay.baseline(cards: snap.cards, log: snap.reviewLog ?? [])
                if base.marked > 0 {
                    snap.cards = base.cards
                    migrated = true
                }
            }
            apply(snap)
            if migrated { saveNow() }
        } catch {
            // 손상된 파일은 덮어쓰지 않도록 백업해 둔다
            let backup = fileURL.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
    }

    private func apply(_ snap: LibrarySnapshot) {
        documents = snap.documents
        cards = snap.cards
        activity = snap.activity
        newIntroduced = snap.newIntroduced ?? [:]
        folders = snap.folders ?? []
        reviewLog = snap.reviewLog ?? []
        studySeconds = snap.studySeconds ?? [:]
        predictions = snap.predictions ?? []
        // 예전 버전에서 만든 튜토리얼 문서도 연습 문서로
        for i in documents.indices where Store.isTutorialPath(documents[i].path) {
            documents[i].isPractice = true
        }
        refreshPractice()
    }

    public var snapshot: LibrarySnapshot {
        LibrarySnapshot(documents: documents, cards: cards, activity: activity, newIntroduced: newIntroduced,
                        folders: folders, reviewLog: reviewLog, studySeconds: studySeconds,
                        predictions: predictions.isEmpty ? nil : predictions)
    }

    public func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveInBackground() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// 지금 바로 저장하고 끝날 때까지 기다린다 (앱을 닫거나 백업하기 전).
    /// 뒤에서 쓰던 저장이 있으면 그것부터 마친다 (같은 줄에서 차례로 쓴다).
    public func saveNow() {
        saveWork?.cancel()
        guard !readOnly else { return }
        let snap = snapshot
        let url = fileURL
        if writeQueue.sync(execute: { Store.write(snap, to: url) }) { onSave?() }
    }

    /// 카드 2만 장이면 JSON 으로 바꾸고 쓰는 데 0.5초쯤 걸린다 (v1.0 성능 기준).
    /// 복습 중에 화면이 멈칫하지 않게, 스냅숏만 지금 찍고 바꾸기·쓰기는 뒤에서 한다.
    private func saveInBackground() {
        saveWork?.cancel()
        guard !readOnly else { return }
        let snap = snapshot
        let url = fileURL
        writeQueue.async { [weak self] in
            guard Store.write(snap, to: url) else { return }
            DispatchQueue.main.async { self?.onSave?() }
        }
    }

    /// 저장은 이 줄에서만 한다: 찍은 순서대로 써서 예전 스냅숏이 새것을 덮지 않는다
    private let writeQueue = DispatchQueue(label: "Engram.Store.write", qos: .utility)

    private static func write(_ snap: LibrarySnapshot, to url: URL) -> Bool {
        do {
            let data = try JSONEncoder().encode(snap)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            NSLog("Engram: 저장 실패 \(error)")
            return false
        }
    }

    /// 백업에서 되살린 라이브러리로 통째로 바꾸고 저장한다 (iCloud 를 켜 두었으면 다른 기기에도 알린다)
    public func replaceLibrary(with snap: LibrarySnapshot) {
        readOnly = false
        apply(snap)
        saveNow()
    }

    /// library.json 파일 자리
    public var libraryFileURL: URL { fileURL }

    /// 다른 기기와 합친 라이브러리로 바꾼다. 동기화를 다시 부르지 않고 이 기기 파일에만 저장한다.
    public func applySynced(_ snap: LibrarySnapshot) {
        guard !readOnly else { return }
        apply(snap)
        saveWork?.cancel()
        let current = snapshot, url = fileURL
        writeQueue.sync { _ = Store.write(current, to: url) }
    }

    // MARK: 연습 문서

    public static func isTutorialPath(_ path: String) -> Bool {
        path.hasSuffix("/Engram/Engram 튜토리얼.pdf")
    }

    private func refreshPractice() {
        practiceIDs = Set(documents.filter { $0.practice }.map(\.id))
    }

    public func isPractice(_ docID: UUID) -> Bool {
        practiceIDs.contains(docID)
    }

    /// 연습 문서를 뺀 진짜 카드
    public var realCards: [Card] {
        practiceIDs.isEmpty ? cards : cards.filter { !practiceIDs.contains($0.docID) }
    }

    // MARK: 문서

    public func document(_ id: UUID) -> DocumentRecord? {
        documents.first { $0.id == id }
    }

    @discardableResult
    public func addDocument(at url: URL) -> DocumentRecord? {
        let path = url.standardizedFileURL.path
        if let i = documents.firstIndex(where: { $0.path == path }) {
            documents[i].lastOpened = Date()
            scheduleSave()
            return documents[i]
        }
        guard let pdf = PDFDocument(url: url) else { return nil }
        let record = DocumentRecord(
            id: UUID(),
            title: url.deletingPathExtension().lastPathComponent,
            path: path,
            bookmark: try? url.bookmarkData(),
            pageCount: pdf.pageCount,
            lastOpened: Date(),
            isPractice: Store.isTutorialPath(path) ? true : nil
        )
        documents.insert(record, at: 0)
        scheduleSave()
        return record
    }

    public func resolvedURL(for doc: DocumentRecord) -> URL? {
        if let data = doc.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                if url.standardizedFileURL.path != doc.path || stale {
                    let id = doc.id
                    DispatchQueue.main.async { [weak self] in
                        self?.updateDocument(id) {
                            $0.path = url.standardizedFileURL.path
                            $0.bookmark = try? url.bookmarkData()
                        }
                    }
                }
                return url
            }
        }
        if !doc.path.isEmpty {
            let url = URL(fileURLWithPath: doc.path)
            if FileManager.default.fileExists(atPath: url.path) { return url }
            // iPad 는 앱을 업데이트하면 앱 폴더 경로가 바뀐다: 같은 이름을 앱이 관리하는 폴더에서 찾는다
            let managed = Store.managedDirectory.appendingPathComponent(url.lastPathComponent)
            if managed.path != url.path, FileManager.default.fileExists(atPath: managed.path) { return managed }
        }
        return pdfFallback?(doc)
    }

    /// 가져온 문서의 공부용 PDF 를 두는 곳
    public static var managedDirectory: URL {
        let dir = defaultDirectory.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    public func addImported(id: UUID, title: String, pdfURL: URL, pageCount: Int, source: SourceInfo) -> DocumentRecord {
        let record = DocumentRecord(
            id: id,
            title: title,
            path: pdfURL.standardizedFileURL.path,
            bookmark: try? pdfURL.bookmarkData(),
            pageCount: pageCount,
            lastOpened: Date(),
            source: source
        )
        documents.insert(record, at: 0)
        scheduleSave()
        return record
    }

    /// 앱이 직접 놓아 둔 PDF 를 문서로 넣는다 (iPad: path 가 비어 있으면 iCloud 의 PDF 를 쓴다)
    @discardableResult
    public func addDocument(id: UUID, title: String, path: String, pageCount: Int) -> DocumentRecord {
        let record = DocumentRecord(id: id, title: title, path: path, pageCount: pageCount, lastOpened: Date())
        documents.insert(record, at: 0)
        scheduleSave()
        return record
    }

    public func document(forSourcePaths paths: [String]) -> DocumentRecord? {
        let wanted = Set(paths)
        return documents.first { record in
            guard let source = record.source else { return false }
            return Set(source.files.map(\.path)) == wanted
        }
    }

    /// 원본 파일들의 현재 위치 (옮겼어도 북마크로 찾는다)
    public func sourceURLs(for doc: DocumentRecord) -> [URL] {
        guard let source = doc.source else { return [] }
        return source.files.compactMap { file in
            if let bookmark = file.bookmark {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
                   FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
            let url = URL(fileURLWithPath: file.path)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    public func sourceChanged(_ doc: DocumentRecord) -> Bool {
        guard let base = doc.source?.modified else { return false }
        let urls = sourceURLs(for: doc)
        guard let newest = Store.newestModification(urls) else { return false }
        return newest.timeIntervalSince(base) > 1
    }

    /// 파일들 중 가장 최근에 고친 때
    public static func newestModification(_ urls: [URL]) -> Date? {
        urls.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    public func relocate(_ id: UUID, to url: URL) {
        updateDocument(id) {
            $0.path = url.standardizedFileURL.path
            $0.bookmark = try? url.bookmarkData()
        }
    }

    public func updateDocument(_ id: UUID, _ change: (inout DocumentRecord) -> Void) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        change(&documents[i])
        scheduleSave()
    }

    /// 읽기를 마칠 때 적은 다음 복습 예상을 남긴다 (오래된 것부터 지워 최근 것만 둔다)
    public func addPrediction(_ p: RecallPrediction) {
        predictions.append(p)
        if predictions.count > Store.predictionLimit {
            predictions.removeFirst(predictions.count - Store.predictionLimit)
        }
        scheduleSave()
    }

    public static let predictionLimit = 500

    /// 이 문서에서 마지막으로 다음 복습을 예상한 때
    public func lastPrediction(docID: UUID) -> Date? {
        predictions.last { $0.docID == docID }?.date
    }

    public func removeDocument(_ id: UUID) {
        documents.removeAll { $0.id == id }
        cards.removeAll { $0.docID == id }
        predictions.removeAll { $0.docID == id }
        scheduleSave()
    }

    /// 페이지 삽입·삭제 후 index 이상인 페이지 번호를 delta 만큼 민다 (카드·요약·페이지 수)
    public func shiftPages(docID: UUID, from index: Int, by delta: Int) {
        for i in cards.indices where cards[i].docID == docID && cards[i].page >= index {
            cards[i].page += delta
        }
        updateDocument(docID) { rec in
            var summaries: [Int: String] = [:]
            for (k, v) in rec.pageSummaries { summaries[k >= index ? k + delta : k] = v }
            rec.pageSummaries = summaries
            rec.pageCount = max(rec.pageCount + delta, 0)
            if let marks = rec.bookmarks {
                rec.bookmarks = marks.map { $0 >= index ? $0 + delta : $0 }.filter { $0 >= 0 }.sorted()
            }
        }
    }

    // MARK: 책갈피

    public func toggleBookmark(docID: UUID, page: Int) {
        updateDocument(docID) { rec in
            var marks = rec.bookmarks ?? []
            if let i = marks.firstIndex(of: page) {
                marks.remove(at: i)
            } else {
                marks.append(page)
                marks.sort()
            }
            rec.bookmarks = marks.isEmpty ? nil : marks
        }
    }

    public func removeBookmark(docID: UUID, page: Int) {
        updateDocument(docID) { rec in
            rec.bookmarks?.removeAll { $0 == page }
            if rec.bookmarks?.isEmpty == true { rec.bookmarks = nil }
        }
    }

    // MARK: 폴더

    public func folder(_ id: UUID) -> Folder? {
        folders.first { $0.id == id }
    }

    @discardableResult
    public func addFolder(name: String, colorIndex: Int, examDate: Date?) -> Folder {
        let folder = Folder(id: UUID(), name: name, colorIndex: colorIndex, examDate: examDate, createdAt: Date())
        folders.append(folder)
        scheduleSave()
        return folder
    }

    public func updateFolder(_ id: UUID, _ change: (inout Folder) -> Void) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        change(&folders[i])
        scheduleSave()
    }

    /// 폴더를 지워도 안의 문서는 폴더 밖으로 나올 뿐 그대로 남는다
    public func removeFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for i in documents.indices where documents[i].folderID == id {
            documents[i].folderID = nil
        }
        scheduleSave()
    }

    /// 폴더에 과목이 정해져 있으면, 과목이 없는 문서를 넣을 때 그 과목으로 정한다
    public func moveDocument(_ docID: UUID, to folderID: UUID?) {
        let folderSubject = folderID.flatMap { folder($0)?.subject }
        updateDocument(docID) { doc in
            doc.folderID = folderID
            if doc.subject == nil, let s = folderSubject { doc.subject = s }
        }
    }

    // MARK: 과목

    public func subject(ofDoc id: UUID) -> StudySubject? {
        document(id)?.subjectKind
    }

    /// 복습에 실제로 쓰는 과목: 설정에서 과목별 복습을 꺼 두면 늘 nil (기본 흐름)
    public func activeSubject(ofDoc id: UUID) -> StudySubject? {
        StudySettings.shared.subjectStages ? subject(ofDoc: id) : nil
    }

    public func setSubject(_ subject: StudySubject?, forDoc id: UUID) {
        updateDocument(id) { $0.subject = subject?.rawValue }
    }

    /// 폴더 과목을 바꾸면 안의 문서 중 과목이 없거나 예전 폴더 과목이던 문서도 같이 바꾼다
    public func setSubject(_ subject: StudySubject?, forFolder id: UUID) {
        guard let current = folder(id) else { return }
        let previous = current.subject
        let next = subject?.rawValue
        guard previous != next else { return }
        updateFolder(id) { $0.subject = next }
        for i in documents.indices where documents[i].folderID == id {
            if documents[i].subject == nil || documents[i].subject == previous {
                documents[i].subject = next
            }
        }
        scheduleSave()
    }

    /// folderID 가 nil 이면 폴더 밖 문서
    public func documents(inFolder folderID: UUID?) -> [DocumentRecord] {
        documents.filter { doc in
            if let f = doc.folderID, folder(f) != nil { return f == folderID }
            return folderID == nil
        }
    }

    public func docIDs(inFolder folderID: UUID) -> Set<UUID> {
        Set(documents.filter { $0.folderID == folderID }.map(\.id))
    }

    // MARK: 카드

    public func card(id: UUID) -> Card? {
        cards.first { $0.id == id }
    }

    public func addCard(_ card: Card) {
        if let i = cards.firstIndex(where: { $0.id == card.id }) {
            cards[i] = card
        } else {
            cards.append(card)
        }
        scheduleSave()
    }

    /// 한꺼번에 넣는다 (덱 가져오기처럼 수천 장일 때). 이미 있는 id 는 건너뛴다.
    public func addCards(_ new: [Card]) {
        guard !new.isEmpty else { return }
        var seen = Set(cards.map(\.id))
        var batch: [Card] = []
        batch.reserveCapacity(new.count)
        for card in new where seen.insert(card.id).inserted { batch.append(card) }
        cards.append(contentsOf: batch)
        scheduleSave()
    }

    public func updateCard(_ card: Card) {
        guard let i = cards.firstIndex(where: { $0.id == card.id }) else { return }
        cards[i] = card
        scheduleSave()
    }

    @discardableResult
    public func removeCard(id: UUID) -> Card? {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return nil }
        let c = cards.remove(at: i)
        scheduleSave()
        return c
    }

    public func cards(docID: UUID) -> [Card] {
        cards.filter { $0.docID == docID }
    }

    /// 오늘 더 시작할 수 있는 새 카드 수 (nil = 제한 없음)
    public var newSlotsLeft: Int? {
        DueCards.newSlotsLeft(limit: StudySettings.shared.newPerDay, introducedToday: newToday)
    }

    public var newToday: Int { newIntroduced[Store.dayKey(Date())] ?? 0 }

    /// 지금 복습할 카드 — 보류 제외, 새 카드는 하루 한도까지만 (오래된 것부터).
    /// 범위를 정하지 않으면 연습 문서 카드는 빠지고, 복귀 모드면 오늘 몫만 (잊었을 것 같은 카드부터) 낸다.
    public func dueCards(now: Date = Date(), docIDs: Set<UUID>?) -> [Card] {
        let due = DueCards.select(from: cards, now: now, docIDs: docIDs, practiceIDs: practiceIDs,
                                  newSlotsLeft: newSlotsLeft, exam: examLookup(now: now))
        if docIDs == nil, let share = comebackShare(due: due, now: now) {
            return DueCards.comebackSelection(due, share: share, now: now)
        }
        return due
    }

    // MARK: 시험

    /// 문서가 든 폴더의 시험 날 (없거나 지났으면 nil)
    public func examDate(ofDoc docID: UUID, now: Date = Date()) -> Date? {
        guard let folderID = document(docID)?.folderID, let exam = folder(folderID)?.examDate,
              now < Calendar.current.startOfDay(for: exam) else { return nil }
        return exam
    }

    /// 다가오는 시험이 있는 폴더의 문서 → 시험 날 (없으면 nil 이라 아무것도 당기지 않는다)
    private func examLookup(now: Date) -> ((UUID) -> Date?)? {
        var byDoc: [UUID: Date] = [:]
        for folder in folders {
            guard let exam = folder.examDate, now < Calendar.current.startOfDay(for: exam) else { continue }
            for doc in documents where doc.folderID == folder.id { byDoc[doc.id] = exam }
        }
        return byDoc.isEmpty ? nil : { byDoc[$0] }
    }

    // MARK: 복귀 모드

    /// 복귀 모드면 오늘 낼 장수 (아니면 nil)
    public func comebackShare(now: Date = Date()) -> Int? {
        let due = DueCards.select(from: cards, now: now, docIDs: nil, practiceIDs: practiceIDs, newSlotsLeft: 0)
        return comebackShare(due: due, now: now)
    }

    private func comebackShare(due: [Card], now: Date) -> Int? {
        guard let plan = StudySettings.shared.comeback else { return nil }
        return Comeback.todayShare(plan, dueReviews: due.filter { $0.srs.phase == .review }.count,
                                   doneToday: scheduledReviewsToday(now: now), now: now)
    }

    /// 오늘 일정대로 푼 복습 수 (복습·가리기)
    public func scheduledReviewsToday(now: Date = Date()) -> Int {
        let start = Calendar.current.startOfDay(for: now)
        var n = 0
        for e in reviewLog.reversed() {
            if e.date < start { break }
            if e.effectiveKind.affectsSchedule, !isPractice(e.docID) { n += 1 }
        }
        return n
    }

    /// 앱을 켜거나 다시 볼 때: 며칠 쉬고 돌아왔으면 복귀 모드를 시작하고, 기간이 끝났으면 끝낸다
    public func updateComeback(now: Date = Date()) {
        let settings = StudySettings.shared
        let due = DueCards.select(from: cards, now: now, docIDs: nil, practiceIDs: practiceIDs, newSlotsLeft: 0)
            .filter { $0.srs.phase == .review }.count
        if let plan = settings.comeback {
            if now >= plan.until || due == 0 { settings.comeback = nil }
            return
        }
        // 기록은 보통 시간순이지만 동기화로 합친 기록도 있어 가장 늦은 때를 찾는다
        let lastStudy = reviewLog.lazy.filter { !self.isPractice($0.docID) }.map(\.date).max()
        let typical = Comeback.typicalDaily(activity: activity, now: now, key: Store.dayKey)
            ?? max(StudySettings.shared.dailyGoal, Comeback.minDaily)
        settings.comeback = Comeback.plan(dueReviews: due, lastStudy: lastStudy, typicalDaily: typical, now: now)
    }

    /// 복귀 모드를 그만두고 밀린 것을 한 번에 낸다
    public func endComeback() {
        StudySettings.shared.comeback = nil
        objectWillChange.send()
    }

    public func dueCards(now: Date = Date(), docID: UUID? = nil) -> [Card] {
        dueCards(now: now, docIDs: docID.map { Set([$0]) })
    }

    public func dueCount(docID: UUID? = nil, now: Date = Date()) -> Int {
        dueCards(now: now, docID: docID).count
    }

    public func dueCount(docIDs: Set<UUID>, now: Date = Date()) -> Int {
        dueCards(now: now, docIDs: docIDs).count
    }

    /// 한도 때문에 오늘 기다리는 새 카드 수
    public var newWaiting: Int {
        let all = realCards.filter { !$0.isSuspended && $0.srs.phase == .new }.count
        guard let slots = newSlotsLeft else { return 0 }
        return max(0, all - slots)
    }

    public func dueWithin(hours: Double, now: Date = Date()) -> Int {
        let limit = now.addingTimeInterval(hours * 3600)
        return realCards.reduce(0) { $0 + (!$1.isSuspended && $1.srs.due > now && $1.srs.due <= limit ? 1 : 0) }
    }

    public var nextDue: Date? {
        realCards.filter { !$0.isSuspended }.map(\.srs.due).filter { $0 > Date() }.min()
    }

    /// 오늘부터 days 일 동안 날마다 예정된 복습 수 (0번째 = 오늘, 밀린 것 포함). 새 카드는 제외.
    public func forecast(days: Int, now: Date = Date()) -> [Int] {
        DueCards.forecast(realCards, days: days, now: now)
    }

    /// 카드에 남긴 내 설명 (비우면 지운다)
    public func setNote(_ id: UUID, _ text: String) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: String? = t.isEmpty ? nil : t
        guard cards[i].note != value else { return }
        cards[i].note = value
        scheduleSave()
    }

    public func setSuspended(_ id: UUID, _ value: Bool) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].suspended = value ? true : nil
        scheduleSave()
    }

    /// 복습 기록을 지우고 새 카드로 되돌린다
    public func resetCard(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].srs = SRSState()
        cards[i].resetAt = Date()
        scheduleSave()
    }

    public func logNewIntroduced(docID: UUID, at date: Date = Date()) {
        guard !isPractice(docID) else { return }
        newIntroduced[Store.dayKey(date), default: 0] += 1
        scheduleSave()
    }

    // MARK: 학습 기록

    public static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 카드를 한 장 풀었다. 연습 문서 카드는 기록하지 않는다. 남긴 기록을 돌려준다 (되돌리기용).
    /// 기록은 지우지 않는다 — 내 기록으로 FSRS 를 맞출 때 카드마다 처음부터의 기록이 필요하다.
    @discardableResult
    public func logReview(_ card: Card, rating: Rating, seconds: Double, kind: ReviewKind,
                          confidence: Confidence? = nil, mistake: MistakeReason? = nil,
                          at date: Date = Date()) -> ReviewEvent? {
        guard !isPractice(card.docID) else { return nil }
        let event = ReviewEvent(cardID: card.id, docID: card.docID, date: date, rating: rating.rawValue,
                                seconds: seconds, kind: kind, confidence: confidence, mistake: mistake)
        activity[Store.dayKey(date), default: 0] += 1
        reviewLog.append(event)
        scheduleSave()
        return event
    }

    /// 방금 한 평가를 되돌린다: 카드 일정, 기록, 그날 복습 수, 새 카드 수까지.
    /// 그 사이에 카드 내용을 고쳤을 수 있으니 일정(srs)만 되돌린다.
    public func undoReview(_ event: ReviewEvent?, restoring card: Card, newIntroduced wasNew: Bool) {
        if let i = cards.firstIndex(where: { $0.id == card.id }) {
            cards[i].srs = card.srs
        }
        if let event {
            if let j = reviewLog.lastIndex(of: event) { reviewLog.remove(at: j) }
            let key = Store.dayKey(event.date)
            if let n = activity[key] { activity[key] = n > 1 ? n - 1 : nil }
            if wasNew, let m = newIntroduced[key] { newIntroduced[key] = m > 1 ? m - 1 : nil }
        }
        scheduleSave()
    }

    /// 카드 한 장에 드는 시간(초). 최근에 떠올린 시간에 평가하는 시간을 조금 더한다.
    public var secondsPerCard: Double {
        let recent = reviewLog.suffix(300).filter { $0.seconds > 0 }
        guard recent.count >= 10 else { return 12 }
        let mean = recent.reduce(0.0) { $0 + min($1.seconds, 60) } / Double(recent.count)
        return mean + 4
    }

    /// n장을 푸는 데 걸릴 것 같은 시간(분)
    public func minutes(forCards n: Int) -> Int {
        guard n > 0 else { return 0 }
        return max(1, Int((Double(n) * secondsPerCard / 60).rounded(.up)))
    }

    public func addStudyTime(_ seconds: Double, at date: Date = Date()) {
        guard seconds > 0 else { return }
        studySeconds[Store.dayKey(date), default: 0] += seconds
        scheduleSave()
    }

    public func events(on day: Date) -> [ReviewEvent] {
        let cal = Calendar.current
        return reviewLog.filter { cal.isDate($0.date, inSameDayAs: day) }
    }

    // MARK: 연속 학습
    //
    // 떠올리기(복습, 가리기 확인, 덮고 쓰기)를 한 날만 센다. 다시 읽기만 한 날은 세지 않는다.
    // 일주일에 하루는 쉬어도 끊기지 않는다. 하루 빠진 건 습관에 거의 영향이 없고 (Lally 외, 2010),
    // 끊긴 기록을 되살릴 수 있으면 의욕이 덜 꺾인다 (Silverman & Barasch, 2023).

    public struct StreakInfo: Equatable {
        /// 이어진 날 수 (쉰 날은 세지 않는다)
        public var days = 0
        /// 최근 7일 안에 쉬는 날을 이미 썼는지
        public var restUsed = false
        /// 오늘은 아직 안 했는지
        public var pendingToday = false

        public init(days: Int = 0, restUsed: Bool = false, pendingToday: Bool = false) {
            self.days = days
            self.restUsed = restUsed
            self.pendingToday = pendingToday
        }
    }

    private func studied(_ day: Date) -> Bool {
        (activity[Store.dayKey(day)] ?? 0) > 0
    }

    public func streakInfo(now: Date = Date()) -> StreakInfo {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var info = StreakInfo()
        info.pendingToday = !studied(today)
        var day = info.pendingToday ? (cal.date(byAdding: .day, value: -1, to: today) ?? today) : today
        var rests: [Date] = []          // 앞뒤로 공부한 날이 있어서 실제로 쓴 쉬는 날 (최근 것부터)
        var pendingRest: Date?
        var first = true
        for _ in 0..<4000 {
            if studied(day) {
                info.days += 1
                if let r = pendingRest {
                    rests.append(r)
                    pendingRest = nil
                }
            } else {
                if pendingRest != nil { break }                                   // 이틀 연속 쉼
                if let last = rests.last,
                   (cal.dateComponents([.day], from: day, to: last).day ?? 0) < 7 { break }   // 일주일에 두 번
                // 어제를 쉬었어도 오늘 하면 이어지니, 오늘 아직 안 했을 때만 맨 앞의 쉬는 날을 봐준다
                if info.days == 0 && !(first && info.pendingToday) { break }
                pendingRest = day
            }
            first = false
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        if let latest = rests.first, (cal.dateComponents([.day], from: latest, to: today).day ?? 99) < 7 {
            info.restUsed = true
        }
        return info
    }

    /// 가장 길게 이어진 연속 학습 (같은 규칙). 앞에서부터 훑다가 일주일 안에 두 번째로 쉬면
    /// 앞의 쉬는 날 다음부터 다시 센다.
    public var longestStreak: Int {
        let cal = Calendar.current
        let days = activity.filter { $0.value > 0 }.keys.compactMap { Store.date(fromKey: $0) }
        guard let start = days.min() else { return 0 }
        let today = cal.startOfDay(for: Date())
        var day = cal.startOfDay(for: start)
        var best = 0, run = 0, sinceRest = 0
        var lastRest: Date?
        var previousIdle = true
        var steps = 0
        while day <= today && steps < 4000 {
            steps += 1
            if studied(day) {
                run += 1
                sinceRest += 1
                best = max(best, run)
                previousIdle = false
            } else {
                if previousIdle || run == 0 {
                    run = 0
                    sinceRest = 0
                    lastRest = nil
                } else if let last = lastRest, (cal.dateComponents([.day], from: last, to: day).day ?? 0) < 7 {
                    run = sinceRest
                    lastRest = day
                    sinceRest = 0
                } else {
                    lastRest = day
                    sinceRest = 0
                }
                previousIdle = true
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return best
    }

    public static func date(fromKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public var reviewedToday: Int { activity[Store.dayKey(Date())] ?? 0 }

    /// 지금 이어지고 있는 연속 학습 일수
    public var streak: Int { streakInfo().days }
}
