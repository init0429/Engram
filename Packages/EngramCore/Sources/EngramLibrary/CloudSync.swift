import Combine
import EngramCore
import Foundation

/// iCloud 로 맥과 iPad 의 라이브러리(문서 목록, 카드, 복습 기록)와 PDF(필기 포함)를 맞춘다.
///
/// iCloud 컨테이너 안의 모습:
///   Engram/devices/<기기 ID>.json   기기마다 하나. 자기 것만 쓰고 남의 것은 읽기만 한다.
///   Engram/pdf/<문서 ID>.pdf        필기가 들어 있는 PDF
///
/// 맥(mirror): 문서는 원래 자리(사용자가 연 파일)에 두고 iCloud 에 사본을 올리고 내린다.
/// iPad(library): iCloud 의 PDF 를 바로 열고 고친다.
///
/// Info.plist 의 EngramICloudContainer 에 컨테이너 ID 가 있고, 앱이 그 컨테이너 권한으로 서명돼 있어야 켜진다.
/// 그렇지 않으면 아무것도 하지 않는다 (state = .notConfigured / .unavailable).
public final class CloudSync: ObservableObject {
    public enum Mode: Sendable {
        case mirror
        case library
    }

    public enum State: Equatable {
        /// 이 빌드에 iCloud 컨테이너가 정해져 있지 않다 (서명·컨테이너 설정 전)
        case notConfigured
        /// iCloud 에 로그인하지 않았거나 이 앱에 iCloud 권한이 없다
        case unavailable
        /// 사용자가 껐다
        case off
        case syncing
        case synced(Date)
        case failed(String)
    }

    public static let infoKey = "EngramICloudContainer"
    /// 다른 기기에서 고친 PDF 로 이 기기 파일을 바꿨다 (userInfo["ids"]: [UUID])
    public static let pdfReplaced = Notification.Name("EngramCloudSyncPDFReplaced")

    #if os(macOS)
    public static let shared = CloudSync(store: .shared, mode: .mirror)
    #else
    public static let shared = CloudSync(store: .shared, mode: .library)
    #endif

    @Published public private(set) var state: State = .notConfigured
    /// 마지막으로 맞출 때 본 다른 기기 이름
    @Published public private(set) var otherDevices: [String] = []
    @Published public var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "sync.enabled")
            enabled ? start() : stop()
        }
    }

    /// 지금 열려 있어서 파일을 바꾸면 안 되는 문서 (앱이 알려 준다)
    public var busyDocuments: () -> Set<UUID> = { [] }

    public let store: Store
    public let mode: Mode
    public var deviceName: String

    /// 컨테이너 안의 Engram 폴더
    public private(set) var root: URL?

    private let defaults = UserDefaults.standard
    private let localDirectory: URL
    private let ledgerURL: URL
    private var ledger: SyncLedger
    private let queue = DispatchQueue(label: "engram.cloudsync", qos: .utility)
    private var query: NSMetadataQuery?
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private var running = false
    private var again = false
    private var observers: [NSObjectProtocol] = []

    public init(store: Store, mode: Mode, localDirectory: URL? = nil) {
        self.store = store
        self.mode = mode
        let dir = localDirectory ?? store.directory
        self.localDirectory = dir
        self.ledgerURL = dir.appendingPathComponent("sync-ledger.json")
        if let data = try? Data(contentsOf: ledgerURL), let saved = try? JSONDecoder().decode(SyncLedger.self, from: data) {
            ledger = saved
        } else {
            ledger = SyncLedger(deviceID: UUID().uuidString)
        }
        enabled = UserDefaults.standard.object(forKey: "sync.enabled") as? Bool ?? true
        #if os(macOS)
        deviceName = Host.current().localizedName ?? "Mac"
        #else
        deviceName = "iPad"
        #endif
    }

    public var deviceID: String { ledger.deviceID }

    /// Info.plist 에 적힌 컨테이너 ID (설정 전 자리표시는 없는 것으로 본다)
    public static var containerIdentifier: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: infoKey) as? String else { return nil }
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("$("), !trimmed.contains("CHANGE-ME") else { return nil }
        return trimmed
    }

    // MARK: 켜고 끄기

    /// 앱이 뜰 때 한 번 부른다
    public func start() {
        guard let id = Self.containerIdentifier else {
            state = .notConfigured
            return
        }
        guard enabled else {
            state = .off
            return
        }
        if observers.isEmpty {
            observers.append(NotificationCenter.default.addObserver(
                forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
                    self?.stop()
                    self?.start()
                })
        }
        // 컨테이너 위치를 묻는 건 오래 걸릴 수 있어서 메인 스레드에서 하지 않는다
        queue.async { [weak self] in
            let container = FileManager.default.url(forUbiquityContainerIdentifier: id)
            DispatchQueue.main.async {
                guard let self, self.enabled else { return }
                guard let container else {
                    self.state = .unavailable
                    return
                }
                self.attach(root: container.appendingPathComponent("Engram", isDirectory: true))
                self.startWatching()
                self.syncNow()
            }
        }
    }

    public func stop() {
        query?.stop()
        query = nil
        timer?.invalidate()
        timer = nil
        pending?.cancel()
        root = nil
        store.onSave = nil
        store.pdfFallback = nil
        state = enabled ? .unavailable : .off
    }

    /// 동기화 폴더를 정한다 (테스트는 아무 폴더나 주고, 저장할 때 저절로 맞추지 않게 한다)
    public func attach(root: URL, syncOnSave: Bool = true) {
        self.root = root
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("devices"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("pdf"), withIntermediateDirectories: true)
        if syncOnSave { store.onSave = { [weak self] in self?.syncSoon() } }
        if mode == .library {
            store.pdfFallback = { [weak self] doc in self?.libraryPDF(for: doc.id) }
        }
    }

    private func startWatching() {
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        q.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) { [weak self] _ in
                self?.syncSoon(after: 2)
            })
        q.start()
        query = q
        let t = Timer(timeInterval: 120, repeats: true) { [weak self] _ in self?.syncSoon() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: 맞추기

    /// 잠시 뒤에 맞춘다 (여러 번 불러도 한 번)
    public func syncSoon(after seconds: Double = 4) {
        guard root != nil, enabled else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.syncNow() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// 지금 맞춘다. 메인 스레드에서 부른다.
    public func syncNow() {
        guard let root, enabled else { return }
        if running {
            again = true
            return
        }
        running = true
        state = .syncing
        let input = gatherInput()
        queue.async { [weak self] in
            guard let self else { return }
            let output = self.performPass(input, root: root)
            DispatchQueue.main.async {
                self.finish(input: input, output: output)
            }
        }
    }

    /// 지금 이 스레드에서 한 번 맞춘다 (테스트용)
    func syncBlocking(now: Date = Date()) {
        guard let root else { return }
        var input = gatherInput()
        input.now = now
        finish(input: input, output: performPass(input, root: root))
    }

    private func finish(input: PassInput, output: PassOutput) {
        running = false
        if let merged = output.merged, merged.changed {
            if store.snapshot == input.library {
                store.applySynced(merged.library)
            } else {
                // 맞추는 사이에 이 기기에서 고친 게 있다: 그걸 먼저 적고 다시 합친다
                again = true
            }
        }
        for (id, url) in output.relocated { store.relocate(id, to: url) }
        for (id, old) in output.adopted {
            store.updateDocument(id) {
                $0.path = ""
                $0.bookmark = nil
            }
            try? FileManager.default.removeItem(at: old)
        }
        if !output.downloaded.isEmpty {
            NotificationCenter.default.post(name: Self.pdfReplaced, object: self, userInfo: ["ids": output.downloaded])
        }
        otherDevices = output.otherDevices
        state = output.errors.first.map(State.failed) ?? .synced(Date())
        if again {
            again = false
            syncSoon(after: 1)
        }
    }

    /// iPad: iCloud 에 있는 문서 PDF (받아 오는 중이면 받기를 시작하고 그래도 주소를 돌려준다)
    public func libraryPDF(for docID: UUID) -> URL? {
        guard let root else { return nil }
        let url = Self.pdfURL(root: root, docID)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) || fm.fileExists(atPath: Self.placeholder(for: url).path) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            return url
        }
        return nil
    }

    /// iPad: 새로 가져온 PDF 를 놓을 곳 (동기화를 안 쓰면 nil)
    public func newLibraryPDFURL(for docID: UUID) -> URL? {
        root.map { Self.pdfURL(root: $0, docID) }
    }

    // MARK: 한 번 맞추기 (파일만 다룬다)

    struct PassInput {
        var library: LibrarySnapshot
        /// mirror: 문서 ID → 이 기기의 PDF
        var localPDFs: [UUID: URL]
        var busy: Set<UUID>
        var now: Date
        /// 합칠 때 두 기기 복습을 다시 풀어 보는 목표 기억률
        var retention: Double = FSRS.defaultRetention
    }

    struct PassOutput {
        var merged: SyncMergeResult?
        /// 다른 기기에서 받은 문서를 이 기기에 새로 둔 곳
        var relocated: [UUID: URL] = [:]
        /// iCloud 에서 받아 이 기기 파일을 바꾼 문서
        var downloaded: [UUID] = []
        /// iPad: 동기화를 켜기 전에 기기 안에 둔 PDF 를 iCloud 로 옮겼다 (문서 ID → 예전 파일)
        var adopted: [UUID: URL] = [:]
        var otherDevices: [String] = []
        var errors: [String] = []
    }

    private func gatherInput() -> PassInput {
        let library = store.snapshot
        var pdfs: [UUID: URL] = [:]
        // 이 기기 안에 있는 PDF (iCloud 사본으로 대신하지 않고)
        let fallback = store.pdfFallback
        store.pdfFallback = nil
        for doc in library.documents where !doc.practice {
            if let url = store.resolvedURL(for: doc) { pdfs[doc.id] = url }
        }
        store.pdfFallback = fallback
        return PassInput(library: library, localPDFs: pdfs, busy: busyDocuments(), now: Date(),
                         retention: StudySettings.shared.retention)
    }

    func performPass(_ input: PassInput, root: URL) -> PassOutput {
        var out = PassOutput()
        let fm = FileManager.default
        ledger.observe(input.library, now: input.now)

        // 1. 다른 기기 파일 읽기
        var remotes: [DeviceFile] = []
        let devicesDir = root.appendingPathComponent("devices", isDirectory: true)
        for url in Self.listing(devicesDir) where url.pathExtension == "json" {
            guard url.deletingPathExtension().lastPathComponent != ledger.deviceID else { continue }
            guard Self.ensureDownloaded(url) else { continue }
            guard let data = Self.coordinatedRead(url),
                  let file = try? JSONDecoder().decode(DeviceFile.self, from: data) else { continue }
            remotes.append(file)
        }
        out.otherDevices = remotes.map(\.deviceName).sorted()

        // 2. 합치기
        let merged = SyncMerge.merge(local: input.library, ledger: ledger, remotes: remotes,
                                     retention: input.retention)
        ledger = merged.ledger
        out.merged = merged

        // 3. 이 기기 파일 쓰기 (바뀌었을 때만)
        let shared = SyncMerge.shareable(merged.library)
        var file = DeviceFile(deviceID: ledger.deviceID, deviceName: deviceName, savedAt: .distantPast,
                              library: shared, stamps: ledger.stamps, tombstones: ledger.tombstones,
                              own: SyncMerge.ownCounters(of: merged.library, ledger: ledger))
        let print = SyncKeys.fingerprint(file)
        let mine = devicesDir.appendingPathComponent(ledger.deviceID + ".json")
        if print != ledger.lastWritten || !fm.fileExists(atPath: mine.path) {
            file.savedAt = input.now
            do {
                let data = try JSONEncoder().encode(file)
                if Self.coordinatedWrite(data, to: mine) {
                    ledger.lastWritten = print
                } else {
                    out.errors.append("iCloud 에 저장하지 못했어요")
                }
            } catch {
                out.errors.append("iCloud 에 저장하지 못했어요")
            }
        }

        // 4. PDF
        let pdfDir = root.appendingPathComponent("pdf", isDirectory: true)
        for doc in shared.documents {
            let remote = Self.pdfURL(root: root, doc.id)
            switch mode {
            case .library:
                // iPad 는 iCloud 파일을 바로 쓴다: 받아 두기만.
                // 동기화를 켜기 전에 기기 안에 둔 PDF 는 iCloud 로 옮긴다.
                if fm.fileExists(atPath: Self.placeholder(for: remote).path) || fm.fileExists(atPath: remote.path) {
                    _ = Self.ensureDownloaded(remote)
                } else if let local = input.localPDFs[doc.id], !input.busy.contains(doc.id),
                          Self.coordinatedCopy(from: local, to: remote, date: Self.modified(local)) {
                    out.adopted[doc.id] = local
                }
            case .mirror:
                syncPDF(doc, local: input.localPDFs[doc.id], remote: remote, busy: input.busy.contains(doc.id), output: &out)
            }
        }
        // 지운 문서의 iCloud 사본은 치운다
        for (key, _) in ledger.tombstones where key.hasPrefix("doc:") {
            guard let id = UUID(uuidString: String(key.dropFirst(4))) else { continue }
            let url = pdfDir.appendingPathComponent(id.uuidString + ".pdf")
            if fm.fileExists(atPath: url.path) { Self.coordinatedDelete(url) }
            ledger.pdfs[id] = nil
        }

        saveLedger()
        return out
    }

    private func syncPDF(_ doc: DocumentRecord, local: URL?, remote: URL, busy: Bool, output out: inout PassOutput) {
        let fm = FileManager.default
        let remoteExists = fm.fileExists(atPath: remote.path) || fm.fileExists(atPath: Self.placeholder(for: remote).path)
        if remoteExists, !Self.ensureDownloaded(remote) { return }   // 받는 중: 다음에
        let localDate = local.flatMap(Self.modified)
        let remoteDate = remoteExists ? Self.modified(remote) : nil
        let last = ledger.pdfs[doc.id]

        var action = PDFSync.plan(local: localDate, remote: remoteDate, last: last)
        if action == .conflict {
            guard !busy, let l = localDate, let r = remoteDate, let local else { return }
            // 나중에 고친 쪽을 쓰고, 다른 쪽은 백업에 남긴다
            if l >= r {
                backup(remote, title: doc.title, note: "다른 기기")
                action = .upload
            } else {
                backup(local, title: doc.title, note: "이 맥")
                action = .download
            }
        }

        switch action {
        case .none, .conflict:
            if last == nil, localDate != nil || remoteDate != nil {
                ledger.pdfs[doc.id] = PDFSyncState(local: localDate, remote: remoteDate)
            }
        case .upload:
            guard let local, let l = localDate else { return }
            if Self.coordinatedCopy(from: local, to: remote, date: l) {
                ledger.pdfs[doc.id] = PDFSyncState(local: l, remote: Self.modified(remote) ?? l)
            } else {
                out.errors.append("‘\(doc.title)’ 을 iCloud 에 올리지 못했어요")
            }
        case .download:
            guard !busy, let r = remoteDate else { return }
            let dest: URL
            if let local {
                dest = local
            } else {
                dest = uniqueManagedURL(title: doc.title)
                out.relocated[doc.id] = dest
            }
            if Self.coordinatedCopy(from: remote, to: dest, date: r) {
                ledger.pdfs[doc.id] = PDFSyncState(local: Self.modified(dest) ?? r, remote: r)
                out.downloaded.append(doc.id)
            } else {
                out.relocated[doc.id] = nil
                out.errors.append("‘\(doc.title)’ 을 iCloud 에서 받지 못했어요")
            }
        }
    }

    private func saveLedger() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        try? data.write(to: ledgerURL, options: .atomic)
    }

    private func backup(_ url: URL, title: String, note: String) {
        let dir = localDirectory.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(Self.safe(title)) (\(note), \(Int(Date().timeIntervalSince1970))).pdf")
        _ = Self.coordinatedCopy(from: url, to: dest, date: Self.modified(url))
    }

    private func uniqueManagedURL(title: String) -> URL {
        let dir = localDirectory.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = Self.safe(title)
        var url = dir.appendingPathComponent(base + ".pdf")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) \(n).pdf")
            n += 1
        }
        return url
    }

    // MARK: 파일 도우미

    static func pdfURL(root: URL, _ id: UUID) -> URL {
        root.appendingPathComponent("pdf", isDirectory: true).appendingPathComponent(id.uuidString + ".pdf")
    }

    static func safe(_ title: String) -> String {
        let cleaned = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "문서" : cleaned
    }

    /// 아직 받지 않은 iCloud 파일은 ".이름.icloud" 로 보일 때가 있다
    public static func placeholder(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
    }

    /// 폴더 안 파일들 (받지 않은 파일은 진짜 이름으로)
    static func listing(_ dir: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var out: [URL] = []
        for name in names {
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                out.append(dir.appendingPathComponent(String(name.dropFirst().dropLast(7))))
            } else if !name.hasPrefix(".") {
                out.append(dir.appendingPathComponent(name))
            }
        }
        return Array(Set(out)).sorted { $0.path < $1.path }
    }

    /// 다 받아져 있으면 true. 아니면 받기를 시작하고 false.
    public static func ensureDownloaded(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.isUbiquitousItem(at: url) || fm.fileExists(atPath: placeholder(for: url).path) else {
            return fm.fileExists(atPath: url.path)
        }
        let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        if values?.ubiquitousItemDownloadingStatus == .current { return true }
        try? fm.startDownloadingUbiquitousItem(at: url)
        return false
    }

    public static func modified(_ url: URL) -> Date? {
        var u = url
        u.removeAllCachedResourceValues()
        return try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    public static func coordinatedRead(_ url: URL) -> Data? {
        var result: Data?
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { u in
            result = try? Data(contentsOf: u)
        }
        return result
    }

    public static func coordinatedWrite(_ data: Data, to url: URL) -> Bool {
        var ok = false
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { u in
            ok = (try? data.write(to: u, options: .atomic)) != nil
        }
        return ok && error == nil
    }

    /// 복사하고 수정 시각을 date 로 맞춘다 (다음에 바뀌었는지 비교할 수 있게)
    public static func coordinatedCopy(from src: URL, to dst: URL, date: Date?) -> Bool {
        let fm = FileManager.default
        var ok = false
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: src, options: [], writingItemAt: dst,
                                                         options: .forReplacing, error: &error) { r, w in
            do {
                try fm.createDirectory(at: w.deletingLastPathComponent(), withIntermediateDirectories: true)
                let tmp = w.deletingLastPathComponent().appendingPathComponent(".engram-\(UUID().uuidString).tmp")
                try fm.copyItem(at: r, to: tmp)
                if let date { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: tmp.path) }
                if fm.fileExists(atPath: w.path) {
                    _ = try fm.replaceItemAt(w, withItemAt: tmp)
                } else {
                    try fm.moveItem(at: tmp, to: w)
                }
                if let date { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: w.path) }
                ok = true
            } catch {
                ok = false
            }
        }
        return ok && error == nil
    }

    public static func coordinatedDelete(_ url: URL) {
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &error) { u in
            try? FileManager.default.removeItem(at: u)
        }
    }
}
