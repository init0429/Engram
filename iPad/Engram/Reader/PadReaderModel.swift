import EngramCore
import EngramLibrary
import PDFKit
import SwiftUI

/// iPad 리더의 상태: PDF 읽고 쓰기, Apple Pencil 로 칠하기·지우기, 빈칸 카드 만들기.
/// 칠하는 방식과 카드는 맥과 같다 (PDFHighlights, EngramTag) — 어느 기기에서 칠했든 서로 알아본다.
final class PadReaderModel: ObservableObject {
    enum Tool: String {
        case highlight
        case eraser
    }

    /// 열려 있는 문서 (동기화가 그 파일을 옮기지 않게)
    static var openDocuments: Set<UUID> = []
    /// 앱이 뒤로 갈 때 모두 저장
    static let saveAll = Notification.Name("EngramPadSaveAll")

    let docID: UUID
    let title: String
    @Published private(set) var document: PDFDocument?
    @Published private(set) var waiting = false
    @Published private(set) var failed = false
    @Published var tool: Tool = .highlight
    @Published var mark: Mark = .key
    @Published var toast: String?
    @Published private(set) var canUndo = false

    private var url: URL?
    private var loadedDate: Date?
    private var dirty = false
    private var saveWork: DispatchWorkItem?
    private var undoStack: [(items: [PDFHighlights.Placed], card: Card?)] = []
    private var attempts = 0
    private var observer: NSObjectProtocol?
    private var toastToken = UUID()
    private var store: Store { Store.shared }

    init(doc: DocumentRecord) {
        docID = doc.id
        title = doc.title
        Self.openDocuments.insert(doc.id)
        observer = NotificationCenter.default.addObserver(forName: Self.saveAll, object: nil, queue: .main) { [weak self] _ in
            self?.save()
        }
        load()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func close() {
        save()
        Self.openDocuments.remove(docID)
        store.updateDocument(docID) { $0.lastOpened = Date() }
    }

    // MARK: 읽기

    func load() {
        guard let record = store.document(docID), let url = store.resolvedURL(for: record) else {
            // iCloud 에서 아직 목록만 받고 파일은 없을 수 있다
            retryLoad()
            return
        }
        self.url = url
        guard CloudSync.ensureDownloaded(url) else {
            retryLoad()
            return
        }
        guard let data = CloudSync.coordinatedRead(url), let doc = PDFDocument(data: data), !doc.isLocked else {
            waiting = false
            failed = true
            return
        }
        loadedDate = CloudSync.modified(url)
        waiting = false
        document = doc
        if doc.pageCount != record.pageCount {
            let n = doc.pageCount
            store.updateDocument(docID) { $0.pageCount = n }
        }
    }

    private func retryLoad() {
        attempts += 1
        guard attempts < 120 else {
            waiting = false
            failed = true
            return
        }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.load() }
    }

    var startPage: Int { store.document(docID)?.lastPage ?? 0 }

    func pageChanged(to index: Int) {
        store.updateDocument(docID) { $0.lastPage = index }
    }

    // MARK: 칠하기

    /// 펜슬로 그은 곳을 칠한다. 핵심·정의 색이면 빈칸 카드도 만든다 (맥에서 칠한 것과 같다).
    func highlight(_ sel: PDFSelection) {
        guard let document, let raw = sel.string else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let gid = UUID()
        let made = PDFHighlights.annotations(for: sel, mark: mark, id: gid)
        guard let page = made.page, !made.items.isEmpty else { return }

        var card: Card?
        if mark.makesCard {
            let answer = TextContext.normalize(text)
            let context = PDFHighlights.sentence(for: sel, on: page, answer: answer) ?? ""
            card = Card(id: gid, docID: docID, page: document.index(for: page), kind: .cloze, mark: mark,
                        prompt: context, answer: answer, rect: made.rect)
        }
        for item in made.items { item.page.addAnnotation(item.annotation) }
        if let card { store.addCard(card) }
        undoStack.append((made.items, card))
        canUndo = true
        markDirty()
        if let card {
            show(card.prompt.isEmpty ? "카드를 만들었어요 (문장을 못 찾아 빈칸만 있어요)" : "빈칸 카드를 만들었어요")
        }
    }

    /// 펜슬이 닿은 곳의 형광펜(같이 칠한 줄 전체)과 그 카드를 지운다
    func erase(at point: CGPoint, on page: PDFPage) {
        guard let document else { return }
        let hit = page.annotations.first { a in
            EngramTag(a.userName) != nil && a.bounds.insetBy(dx: -4, dy: -4).contains(point)
        }
        guard let hit, let tag = EngramTag(hit.userName) else { return }
        let items = PDFHighlights.annotations(withID: tag.id, in: document)
        for item in items { item.page.removeAnnotation(item.annotation) }
        let card = store.removeCard(id: tag.id)
        undoStack.append((items, card))
        canUndo = true
        markDirty()
        show(card == nil ? "지웠어요" : "형광펜과 카드를 지웠어요")
    }

    /// 방금 한 것을 되돌린다 (칠했으면 지우고, 지웠으면 되살린다)
    func undoLast() {
        guard let last = undoStack.popLast() else { return }
        let present = last.items.contains { $0.page.annotations.contains($0.annotation) }
        if present {
            for item in last.items { item.page.removeAnnotation(item.annotation) }
            if let card = last.card { store.removeCard(id: card.id) }
        } else {
            for item in last.items { item.page.addAnnotation(item.annotation) }
            if let card = last.card { store.addCard(card) }
        }
        canUndo = !undoStack.isEmpty
        markDirty()
    }

    func toggleTool() {
        tool = tool == .highlight ? .eraser : .highlight
        show(tool == .highlight ? "형광펜" : "지우개")
    }

    private func show(_ text: String) {
        toast = text
        let token = UUID()
        toastToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.toast = nil
        }
    }

    // MARK: 저장

    private func markDirty() {
        dirty = true
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func save() {
        saveWork?.cancel()
        guard dirty, let document, let url, let data = document.dataRepresentation() else { return }
        // 연 뒤에 다른 기기에서 바뀌었으면 그 판은 백업해 두고 이 기기 것을 쓴다 (나중에 고친 쪽)
        if let loadedDate, let current = CloudSync.modified(url), current.timeIntervalSince(loadedDate) > 1 {
            backup(url)
        }
        if CloudSync.coordinatedWrite(data, to: url) {
            dirty = false
            loadedDate = CloudSync.modified(url)
            CloudSync.shared.syncSoon()
        } else {
            show("저장하지 못했어요")
        }
    }

    private func backup(_ url: URL) {
        let dir = Store.shared.directory.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let dest = dir.appendingPathComponent("\(safe) (다른 기기, \(Int(Date().timeIntervalSince1970))).pdf")
        _ = CloudSync.coordinatedCopy(from: url, to: dest, date: nil)
    }
}
