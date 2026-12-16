import EngramCore
import Foundation

/// 전체 백업과 복원, 날마다 남기는 자동 백업 (v1.0).
/// - 전체 백업: 카드·기록(library.json)과 문서 PDF(필기 포함)를 ZIP 하나로. 다른 맥·iPad 에서도 되살린다.
/// - 자동 백업: 하루에 한 번 library.json 사본을 Backups/Auto 에 두고 최근 것만 남긴다. PDF 는 넣지 않는다.
/// - 복원하기 전의 라이브러리는 Backups 에 남겨서, 잘못 되살려도 되돌릴 수 있다.
public enum LibraryBackup {
    public static let format = 1
    static let manifestName = "engram-backup.json"
    static let libraryName = "library.json"

    public struct Manifest: Codable, Equatable, Sendable {
        public struct Item: Codable, Equatable, Sendable {
            public var id: UUID
            public var title: String
            /// 묶음 안 PDF 이름 (파일을 못 찾았으면 nil)
            public var file: String?
        }

        public var format: Int
        public var created: Date
        public var appVersion: String
        public var documents: [Item]
        public var cards: Int
        public var reviews: Int

        /// 묶지 못한 문서 (PDF 를 못 찾음)
        public var missing: [String] { documents.filter { $0.file == nil }.map(\.title) }
    }

    public enum Failure: LocalizedError, Equatable {
        case notBackup
        case newerFormat
        case unreadableLibrary

        public var errorDescription: String? {
            switch self {
            case .notBackup: return "Engram 백업 파일이 아니에요."
            case .newerFormat: return "더 새 버전의 Engram에서 만든 백업이에요. 앱을 먼저 업데이트해 주세요."
            case .unreadableLibrary: return "백업 안의 카드 기록을 읽지 못했어요."
            }
        }
    }

    public struct RestoreReport: Equatable, Sendable {
        public var documents: Int
        public var restoredFiles: Int
        public var cards: Int
        public var reviews: Int
        /// 복원하기 전 라이브러리를 남긴 곳
        public var safetyCopy: URL?
    }

    // MARK: 전체 백업

    /// 파일 이름 보기: "Engram 백업 2026-12-17.zip"
    public static func suggestedName(now: Date = Date()) -> String {
        "Engram 백업 \(day(now)).zip"
    }

    /// 묶을 것: 지금 라이브러리와 문서마다 찾은 PDF 파일 (저장소에서 꺼내는 일은 메인 스레드에서)
    public struct Source: @unchecked Sendable {
        public let snapshot: LibrarySnapshot
        public let files: [UUID: URL]
    }

    public static func source(_ store: Store) -> Source {
        var files: [UUID: URL] = [:]
        for doc in store.documents {
            if let url = store.resolvedURL(for: doc) { files[doc.id] = url }
        }
        return Source(snapshot: store.snapshot, files: files)
    }

    @discardableResult
    public static func write(_ store: Store, to url: URL, appVersion: String, now: Date = Date()) throws -> Manifest {
        try write(source(store), to: url, appVersion: appVersion, now: now)
    }

    /// 백업 파일을 만든다 (뒤 스레드에서 불러도 된다)
    @discardableResult
    public static func write(_ source: Source, to url: URL, appVersion: String, now: Date = Date()) throws -> Manifest {
        let snap = source.snapshot
        let encoder = JSONEncoder()
        let library = try encoder.encode(snap)
        var items: [Manifest.Item] = []
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).part")
        try? FileManager.default.removeItem(at: tmp)
        let zip = try ZipArchive.Writer(url: tmp, date: now)
        do {
            try zip.add(libraryName, data: library)
            for doc in snap.documents {
                var item = Manifest.Item(id: doc.id, title: doc.title, file: nil)
                if let src = source.files[doc.id], let pdf = try? Data(contentsOf: src) {
                    let name = "documents/\(doc.id.uuidString).pdf"
                    try zip.add(name, data: pdf, compress: false)
                    item.file = name
                }
                items.append(item)
            }
            // 파일에는 초 단위로 적으니 돌려주는 값도 맞춘다
            let created = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
            let manifest = Manifest(format: format, created: created, appVersion: appVersion, documents: items,
                                    cards: snap.cards.count, reviews: snap.reviewLog?.count ?? 0)
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try zip.add(manifestName, data: try encoder.encode(manifest))
            try zip.finish()
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: tmp, to: url)
            return manifest
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    /// 백업 안에 무엇이 있는지만 본다 (복원하기 전에 보여 줄 때)
    public static func inspect(_ url: URL) throws -> Manifest {
        let zip: ZipArchive.Reader
        do { zip = try ZipArchive.Reader(url: url) } catch { throw Failure.notBackup }
        return try manifest(in: zip)
    }

    static func manifest(in zip: ZipArchive.Reader) throws -> Manifest {
        guard let data = try zip.data(manifestName) else { throw Failure.notBackup }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let m = try? decoder.decode(Manifest.self, from: data) else { throw Failure.notBackup }
        guard m.format <= format else { throw Failure.newerFormat }
        return m
    }

    /// 백업으로 라이브러리를 바꾼다. 문서 PDF 는 데이터 폴더의 Documents 에 새로 두고 그 파일을 가리키게 한다.
    @discardableResult
    public static func restore(from url: URL, into store: Store, now: Date = Date()) throws -> RestoreReport {
        let zip: ZipArchive.Reader
        do { zip = try ZipArchive.Reader(url: url) } catch { throw Failure.notBackup }
        let manifest = try manifest(in: zip)
        guard let data = try zip.data(libraryName) else { throw Failure.unreadableLibrary }
        var snap = try decodeLibrary(data)

        let safety = try safetyCopy(store, now: now)
        let folder = store.directory.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var restored = 0
        let files = Dictionary(manifest.documents.compactMap { item in item.file.map { (item.id, $0) } },
                               uniquingKeysWith: { a, _ in a })
        for i in snap.documents.indices {
            let doc = snap.documents[i]
            guard let name = files[doc.id], let pdf = try zip.data(name) else { continue }
            let dest = folder.appendingPathComponent("Restored-\(doc.id.uuidString).pdf")
            try pdf.write(to: dest, options: .atomic)
            snap.documents[i].path = dest.standardizedFileURL.path
            snap.documents[i].bookmark = try? dest.bookmarkData()
            restored += 1
        }
        store.replaceLibrary(with: snap)
        return RestoreReport(documents: snap.documents.count, restoredFiles: restored, cards: snap.cards.count,
                             reviews: snap.reviewLog?.count ?? 0, safetyCopy: safety)
    }

    static func decodeLibrary(_ data: Data) throws -> LibrarySnapshot {
        guard var snap = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else {
            throw Failure.unreadableLibrary
        }
        if snap.isFromNewerApp { throw Failure.newerFormat }
        if snap.needsMigration { _ = snap.migrate(retention: StudySettings.shared.retention) }
        return snap
    }

    /// 지금 라이브러리를 Backups/복원 전 … 에 남긴다 (라이브러리가 비어 있으면 nil)
    static func safetyCopy(_ store: Store, now: Date) throws -> URL? {
        let src = store.libraryFileURL
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let dir = store.directory.appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("복원 전 \(stamp(now))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(libraryName)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    // MARK: 자동 백업

    public struct AutoBackup: Identifiable, Equatable, Sendable {
        public var id: URL { url }
        public let url: URL
        /// "2026-12-17"
        public let day: String
        public let size: Int
    }

    static func autoFolder(_ store: Store) -> URL {
        store.directory.appendingPathComponent("Backups", isDirectory: true).appendingPathComponent("Auto", isDirectory: true)
    }

    /// 오늘 것이 없으면 library.json 사본을 남기고, 오래된 것은 keep 개만 남기고 지운다. 새로 남겼으면 그 파일.
    @discardableResult
    public static func autoBackup(_ store: Store, now: Date = Date(), keep: Int = 10) -> URL? {
        let src = store.libraryFileURL
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let folder = autoFolder(store)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("library-\(day(now)).json")
        var made: URL?
        if !FileManager.default.fileExists(atPath: dest.path), (try? FileManager.default.copyItem(at: src, to: dest)) != nil {
            made = dest
        }
        let all = autoBackups(store)
        for old in all.dropFirst(max(1, keep)) { try? FileManager.default.removeItem(at: old.url) }
        return made
    }

    /// 새것부터
    public static func autoBackups(_ store: Store) -> [AutoBackup] {
        let folder = autoFolder(store)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix("library-") && $0.hasSuffix(".json") }
            .sorted(by: >)
            .map { name in
                let url = folder.appendingPathComponent(name)
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                let day = String(name.dropFirst("library-".count).dropLast(".json".count))
                return AutoBackup(url: url, day: day, size: size)
            }
    }

    /// 자동 백업한 날로 카드와 기록을 되돌린다 (PDF 와 필기는 그대로)
    @discardableResult
    public static func restoreAuto(_ backup: AutoBackup, into store: Store, now: Date = Date()) throws -> RestoreReport {
        let snap = try decodeLibrary(try Data(contentsOf: backup.url))
        let safety = try safetyCopy(store, now: now)
        store.replaceLibrary(with: snap)
        return RestoreReport(documents: snap.documents.count, restoredFiles: 0, cards: snap.cards.count,
                             reviews: snap.reviewLog?.count ?? 0, safetyCopy: safety)
    }

    // MARK: 날짜 글자

    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmmss"
        return f.string(from: date)
    }
}
