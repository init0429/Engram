import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case home
    case review
    case cards
    case search
    case folder(UUID)
    case document(UUID)
}

struct ReviewRequest: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var docID: UUID?
    /// 이 문서들에서 기한이 된 카드 (폴더 복습)
    var docIDs: Set<UUID>? = nil
    /// 지정되면 기한과 상관없이 이 카드들로 퀴즈
    var cardIDs: [UUID]?
    /// 몰아보기 — 풀어도 복습 일정은 바뀌지 않는다
    var cram: Bool = false
    /// 읽기 전에 먼저 떠올려 보기 — 몰아보기처럼 일정은 그대로, 기록에는 '먼저 떠올리기'로 남는다
    var pretest: Bool = false
    /// 몇 분만 할지 (nil = 끝까지)
    var minutes: Int? = nil
    /// 끝나면 돌아갈 문서
    var returnTo: UUID? = nil

    static func == (a: ReviewRequest, b: ReviewRequest) -> Bool { a.id == b.id }
}

/// 읽기를 마칠 때 묻는 것: 이 문서에서 이번에 만든 카드를 다음 복습에서 얼마나 떠올릴지
struct PredictionAsk: Identifiable {
    let id = UUID()
    let docID: UUID
    let title: String
    let cardIDs: [UUID]
}

final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var selection: SidebarItem? = .home {
        didSet { selectionChanged(from: oldValue) }
    }
    @Published var review: ReviewRequest?
    /// 파일을 가져오는 중이면 화면에 띄울 문구
    @Published var importStatus: String?
    /// 진행 중인 작업을 그만둘 수 있으면 그 방법 (글자 인식)
    @Published var importCancel: (() -> Void)?
    /// 폴더 만들기·고치기 창
    @Published var folderDraft: FolderDraft?
    /// 읽기를 마칠 때 물어볼 다음 복습 예상
    @Published var predictionAsk: PredictionAsk?
    /// 문서를 연 때 (이번에 읽으면서 만든 카드를 가린다)
    private var readingSince: [UUID: Date] = [:]
    /// 전체 검색 상태 (화면을 오가도 결과가 남도록 여기에 둔다)
    let librarySearch = LibrarySearch()

    private var controllers: [UUID: ReaderController] = [:]
    private var recent: [UUID] = []
    private let maxOpen = 4

    private var store: Store { Store.shared }

    // MARK: 읽기를 마칠 때

    /// 문서를 떠나면, 이번에 카드를 몇 장 넘게 만들었을 때 다음 복습에서 얼마나 떠올릴지 묻는다.
    /// 복습하러 가거나 다시 가져오는 중이면 묻지 않는다.
    private func selectionChanged(from old: SidebarItem?) {
        guard old != selection else { return }
        if case .document(let id) = selection { readingSince[id] = Date() }
        guard case .document(let left) = old, let since = readingSince.removeValue(forKey: left) else { return }
        guard importStatus == nil, selection != .review, review == nil, predictionAsk == nil,
              StudySettings.shared.askPrediction,
              let doc = store.document(left), !doc.practice else { return }
        let made = store.cards.filter { $0.docID == left && $0.createdAt >= since && !$0.isSuspended }.map(\.id)
        guard StudyStats.shouldAskPrediction(newCards: made.count, lastAsked: store.lastPrediction(docID: left),
                                             now: Date()) else { return }
        predictionAsk = PredictionAsk(docID: left, title: doc.title, cardIDs: made)
    }

    // MARK: 열기

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImportKind.contentTypes + [UTType(filenameExtension: "apkg")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "공부할 파일을 고르세요. 사진은 여러 장 고르면 한 문서로 묶여요."
        if panel.runModal() == .OK {
            open(urls: panel.urls)
        }
    }

    func open(urls all: [URL]) {
        // Anki 덱은 카드로 가져온다
        let anki = all.filter { $0.pathExtension.lowercased() == "apkg" }
        if !anki.isEmpty {
            DispatchQueue.main.async { self.importAnki(anki) }
        }
        let urls = all.filter { $0.pathExtension.lowercased() != "apkg" }
        guard !urls.isEmpty else { return }
        // Keynote·Pages·Numbers 는 바꾸지 않고 PDF 로 내보내라고 안내한다
        let iWork = urls.filter { ImportKind.of($0) == .iwork }
        let supported = urls.filter { Importer.isSupported($0) && ImportKind.of($0) != .iwork }
        let unsupported = urls.filter { !Importer.isSupported($0) }

        var last: DocumentRecord?
        for url in supported where ImportKind.of(url) == .pdf {
            if let rec = store.addDocument(at: url) { last = rec }
        }
        let others = supported.filter { ImportKind.of($0) != .pdf }
        if others.isEmpty {
            if let last { selection = .document(last.id) }
        } else {
            importFiles(others, fallback: last)
        }
        if !unsupported.isEmpty {
            DispatchQueue.main.async { self.showUnsupported(unsupported) }
        }
        if !iWork.isEmpty {
            DispatchQueue.main.async { self.showExportAsPDF(iWork) }
        }
    }

    /// Keynote·Pages·Numbers 파일: 그 앱에서 PDF 로 내보내는 방법을 알려 주고, 원하면 그 앱에서 연다
    private func showExportAsPDF(_ urls: [URL]) {
        let apps = Array(Set(urls.compactMap(ImportKind.iWorkAppName(for:)))).sorted()
        let appList = apps.joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = "\(appList) 파일은 PDF로 내보낸 다음 열어 주세요"
        let names = urls.prefix(5).map(\.lastPathComponent).joined(separator: ", ")
        let more = urls.count > 5 ? " 외 \(urls.count - 5)개" : ""
        alert.informativeText = """
        \(names)\(more)

        1. \(appList)에서 파일을 열어요.
        2. 메뉴 막대에서 파일 > 내보내기 > PDF…를 골라 저장해요.
        3. 저장한 PDF를 Engram으로 끌어다 놓거나 ⌘O로 열어요.

        필기와 카드는 PDF에 저장돼요. 원본을 고쳤으면 다시 PDF로 내보내서 열면 돼요.
        """
        alert.addButton(withTitle: apps.count == 1 ? "\(appList)에서 열기" : "원래 앱에서 열기")
        alert.addButton(withTitle: "닫기")
        if alert.runModal() == .alertFirstButtonReturn {
            for url in urls { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: 다른 형식 가져오기

    private func importFiles(_ urls: [URL], fallback: DocumentRecord?) {
        guard importStatus == nil else {
            NSSound.beep()
            return
        }
        importStatus = "가져오는 중…"
        Task { @MainActor in
            var last = fallback
            var failures: [(String, Error)] = []
            for group in Importer.groups(for: urls) {
                let paths = group.urls.map { $0.standardizedFileURL.path }
                if let existing = self.store.document(forSourcePaths: paths) {
                    last = existing
                    continue
                }
                do {
                    last = try await Importer.importGroup(group) { message in
                        self.importStatus = message
                    }
                } catch {
                    failures.append((group.title, error))
                }
            }
            self.importStatus = nil
            if let last { self.selection = .document(last.id) }
            if !failures.isEmpty { self.showImportErrors(failures) }
        }
    }

    /// 원본에서 다시 변환한다. 필기는 같은 페이지로 옮긴다.
    func reimport(_ doc: DocumentRecord, confirm: Bool = true) {
        guard importStatus == nil else {
            NSSound.beep()
            return
        }
        // 예전 버전에서 Keynote·Pages·Numbers 를 바꿔 둔 문서: 이제는 그 앱에서 PDF 로 내보내야 한다
        if doc.importKind == .iwork {
            let urls = store.sourceURLs(for: doc)
            if urls.isEmpty {
                showImportErrors([(doc.title, ImportError.sourceMissing)])
            } else {
                showExportAsPDF(urls)
            }
            return
        }
        if confirm {
            let alert = NSAlert()
            alert.messageText = "원본에서 다시 가져올까요?"
            alert.informativeText = "필기는 같은 페이지로 옮겨 드려요. 원본 내용이 많이 바뀌었으면 위치가 조금 어긋날 수 있어요."
            alert.addButton(withTitle: "다시 가져오기")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        // 열려 있던 화면을 닫고 저장한 다음 파일을 바꾼다
        let wasSelected = selection == .document(doc.id)
        controllers[doc.id]?.flush()
        controllers[doc.id] = nil
        recent.removeAll { $0 == doc.id }
        if wasSelected { selection = .home }

        importStatus = "\(doc.title) 다시 가져오는 중…"
        Task { @MainActor in
            do {
                let result = try await Importer.reimport(doc) { message in
                    self.importStatus = message
                }
                self.importStatus = nil
                PageImageCache.shared.reset()
                if wasSelected { self.selection = .document(doc.id) }
                if result.dropped > 0 {
                    let alert = NSAlert()
                    alert.messageText = "다시 가져왔어요"
                    alert.informativeText = "원본 페이지 수가 줄어서 필기 \(result.dropped)개는 옮길 곳이 없어 빠졌어요."
                    alert.runModal()
                }
            } catch {
                self.importStatus = nil
                if wasSelected { self.selection = .document(doc.id) }
                self.showImportErrors([(doc.title, error)])
            }
        }
    }

    func revealSource(_ doc: DocumentRecord) {
        let urls = store.sourceURLs(for: doc)
        if urls.isEmpty {
            showImportErrors([(doc.title, ImportError.sourceMissing)])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    /// 필기가 들어간 PDF 를 원하는 곳에 복사한다
    func exportAnnotatedPDF(_ doc: DocumentRecord) {
        controllers[doc.id]?.flush()
        guard let source = store.resolvedURL(for: doc) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(doc.title).pdf"
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.copyItem(at: source, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func showImportErrors(_ failures: [(String, Error)]) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        if failures.count == 1 {
            alert.messageText = "\(failures[0].0) 파일을 열지 못했어요"
            alert.informativeText = failures[0].1.localizedDescription
        } else {
            alert.messageText = "파일 \(failures.count)개를 열지 못했어요"
            alert.informativeText = failures.map { "\($0.0): \($0.1.localizedDescription)" }.joined(separator: "\n\n")
        }
        let wantsLibreOffice = failures.contains { ($0.1 as? ImportError)?.wantsLibreOffice == true }
        alert.addButton(withTitle: "확인")
        if wantsLibreOffice { alert.addButton(withTitle: "LibreOffice 받기") }
        if alert.runModal() == .alertSecondButtonReturn, wantsLibreOffice {
            NSWorkspace.shared.open(ImportError.libreOfficeDownload)
        }
    }

    private func showUnsupported(_ urls: [URL]) {
        let names = urls.prefix(5).map(\.lastPathComponent).joined(separator: ", ")
        let more = urls.count > 5 ? " 외 \(urls.count - 5)개" : ""
        let alert = NSAlert()
        alert.messageText = "열 수 없는 형식이에요"
        alert.informativeText = "\(names)\(more)\n\n열 수 있는 형식은 설정(⌘,)의 '파일' 탭에서 볼 수 있어요."
        alert.runModal()
    }

    func controller(for doc: DocumentRecord) -> ReaderController? {
        if let c = controllers[doc.id] {
            touch(doc.id)
            return c
        }
        guard let url = store.resolvedURL(for: doc),
              let c = ReaderController(record: doc, url: url) else { return nil }
        controllers[doc.id] = c
        touch(doc.id)
        return c
    }

    func existingController(_ id: UUID) -> ReaderController? { controllers[id] }

    /// 지금 화면에 열린 문서의 리더 (메뉴 막대의 '문서' 메뉴가 쓴다)
    /// 지금 보고 있거나 아직 저장하지 않은 필기가 있는 문서 (동기화가 그 PDF 를 바꾸지 않게).
    /// 다른 문서로 넘어가면 저장하고 쉬므로, 그런 문서는 받아 온 뒤에 다시 연다.
    var openDocumentIDs: Set<UUID> {
        var ids = Set(controllers.filter { $0.value.hasUnsavedChanges }.keys)
        if let active = activeReader { ids.insert(active.docID) }
        return ids
    }

    /// 다른 기기에서 고친 PDF 를 받았으면 쉬고 있는 리더를 버려서 다음에 열 때 새 파일을 읽게 한다
    /// 백업에서 되살린 뒤: 열린 문서를 모두 닫고 홈으로 (예전 PDF 를 계속 고치지 않게)
    func closeAllReaders() {
        saveAll()
        selection = .home
        controllers.removeAll()
        recent.removeAll()
    }

    func dropStaleReaders(_ ids: [UUID]) {
        for id in ids where activeReader?.docID != id {
            if controllers[id]?.hasUnsavedChanges == true { continue }
            controllers[id] = nil
        }
    }

    var activeReader: ReaderController? {
        if case .document(let id) = selection { return controllers[id] }
        return nil
    }

    private func touch(_ id: UUID) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        while recent.count > maxOpen {
            let evicted = recent.removeLast()
            // 지금 보고 있는 문서는 내보내지 않는다
            if selection == .document(evicted) { recent.insert(evicted, at: 1); break }
            // 이 함수는 화면을 그리는 중에 불릴 수 있어서, 저장(상태 변경)은 다음 차례로 미룬다
            if let c = controllers.removeValue(forKey: evicted) {
                DispatchQueue.main.async { c.flush() }
            }
        }
    }

    func remove(_ doc: DocumentRecord) {
        controllers[doc.id]?.flush()
        controllers[doc.id] = nil
        recent.removeAll { $0 == doc.id }
        if selection == .document(doc.id) { selection = .home }
        store.removeDocument(doc.id)
        // 가져오면서 만든 공부용 PDF 는 휴지통으로 (원본은 그대로)
        if doc.isImported, doc.path.hasPrefix(Store.managedDirectory.path) {
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: doc.path), resultingItemURL: nil)
        }
    }

    func relocate(_ doc: DocumentRecord) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.message = "\(doc.title) 파일을 찾아 주세요"
        if panel.runModal() == .OK, let url = panel.url {
            controllers[doc.id]?.flush()
            store.relocate(doc.id, to: url)
            controllers[doc.id] = nil
            objectWillChange.send()
        }
    }

    // MARK: 카드 관리

    /// 질문·가리개 카드는 페이지 위 표식까지 함께 지운다
    func deleteCard(_ card: Card) {
        if card.kind != .cloze, let doc = store.document(card.docID), let c = controller(for: doc) {
            c.deleteCard(card)
        } else {
            store.removeCard(id: card.id)
        }
    }

    /// 질문 카드는 PDF 속 메모 내용도 같이 고친다
    func editCard(_ card: Card, prompt: String, answer: String) {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !a.isEmpty else { return }
        if card.kind == .question, let doc = store.document(card.docID), let c = controller(for: doc) {
            c.setQuestionText(id: card.id, question: p, answer: a)
        } else {
            var updated = card
            updated.prompt = card.kind == .cloze ? TextContext.normalize(p) : p
            updated.answer = card.kind == .cloze ? TextContext.normalize(a) : a
            store.updateCard(updated)
        }
    }

    // MARK: 내보내기

    func exportNotes(docID: UUID) {
        guard let doc = store.document(docID), let c = controller(for: doc) else { return }
        c.flush()
        let md = Exporter.markdown(record: store.document(docID) ?? doc, document: c.document,
                                   cards: store.cards(docID: docID))
        Exporter.save(md, name: "\(doc.title) 학습 노트.md", type: UTType(filenameExtension: "md") ?? .plainText)
    }

    /// docID 가 없으면 모든 카드
    func exportCards(docID: UUID? = nil) {
        let cards = docID.map { store.cards(docID: $0) } ?? store.realCards
        let result = Exporter.ankiCSV(cards: cards) { id in Store.shared.document(id)?.title ?? "문서" }
        let name = docID.flatMap { store.document($0)?.title }.map { "\($0) 카드.csv" } ?? "Engram 카드.csv"
        Exporter.save(result.text, name: name, type: .commaSeparatedText)
        if result.skipped > 0 {
            let alert = NSAlert()
            alert.messageText = "카드 \(result.exported)장을 내보냈어요"
            alert.informativeText = "그림으로 된 카드 \(result.skipped)장은 텍스트로 옮길 수 없어서 뺐어요."
            alert.runModal()
        }
    }

    // MARK: Anki 덱

    func presentAnkiImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "apkg")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Anki에서 내보낸 덱(.apkg)을 고르세요."
        if panel.runModal() == .OK { importAnki(panel.urls) }
    }

    /// .apkg 를 카드로 가져온다. 덱마다 카드 목록 PDF 문서가 하나씩 생긴다.
    func importAnki(_ urls: [URL]) {
        let ask = NSAlert()
        ask.messageText = urls.count == 1 ? "Anki 덱 \(urls[0].lastPathComponent)을 가져올까요?" : "Anki 덱 \(urls.count)개를 가져올까요?"
        ask.informativeText = """
        덱마다 카드 목록 PDF가 하나씩 생기고, 카드는 그 문서에 들어가요.
        Anki에서 복습하던 일정을 이어 가거나, 모두 새 카드로 시작할 수 있어요.
        """
        ask.addButton(withTitle: "일정 이어 가기")
        ask.addButton(withTitle: "새 카드로 시작")
        ask.addButton(withTitle: "취소")
        let answer = ask.runModal()
        guard answer != .alertThirdButtonReturn else { return }
        let keep = answer == .alertFirstButtonReturn

        guard importStatus == nil else {
            NSSound.beep()
            return
        }
        importStatus = "Anki 덱 가져오는 중…"
        let folder = AnkiPackage.documentsFolder(store)
        Task { @MainActor in
            var total = (documents: [UUID](), cards: 0, scheduled: 0, suspended: 0, skipped: 0, withMedia: 0)
            var failures: [String] = []
            for url in urls {
                do {
                    try AnkiPackage.checkNotImported(url, in: self.store)
                    self.importStatus = "\(url.deletingPathExtension().lastPathComponent) 가져오는 중…"
                    // 덱 읽기와 PDF 만들기는 뒤에서 (카드가 수만 장이면 몇 초 걸린다)
                    let prepared = try await Task.detached(priority: .userInitiated) {
                        try AnkiPackage.prepare(url, folder: folder, keepSchedule: keep)
                    }.value
                    let r = AnkiPackage.commit(prepared, into: self.store)
                    total.documents += r.documents
                    total.cards += r.cards
                    total.scheduled += r.scheduled
                    total.suspended += r.suspended
                    total.skipped += r.skipped
                    total.withMedia += r.withMedia
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            self.importStatus = nil
            if let first = total.documents.first { self.selection = .document(first) }

            let alert = NSAlert()
            if total.cards > 0 {
                alert.messageText = "카드 \(total.cards)장을 가져왔어요"
                var lines = ["문서 \(total.documents.count)개가 생겼어요."]
                if keep { lines.append("Anki 일정을 이어 간 카드 \(total.scheduled)장, 나머지는 새 카드예요.") }
                if total.suspended > 0 { lines.append("Anki에서 멈춘 카드 \(total.suspended)장은 멈춘 채로 가져왔어요.") }
                if total.withMedia > 0 { lines.append("그림·소리가 들어간 카드 \(total.withMedia)장은 글자만 가져왔어요.") }
                if total.skipped > 0 { lines.append("내용이 없는 카드 \(total.skipped)장은 뺐어요.") }
                lines += failures
                alert.informativeText = lines.joined(separator: "\n")
            } else {
                alert.alertStyle = .warning
                alert.messageText = "가져오지 못했어요"
                alert.informativeText = failures.joined(separator: "\n")
            }
            alert.runModal()
        }
    }

    /// 카드를 Anki 덱(.apkg)으로. 그림 카드는 쪽 그림을 함께 넣는다.
    func exportAnkiPackage(docID: UUID? = nil) {
        let cards = docID.map { store.cards(docID: $0) } ?? store.realCards
        guard !cards.isEmpty else { NSSound.beep(); return }
        let base = docID.flatMap { store.document($0)?.title } ?? "Engram"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(base) 카드.apkg"
        panel.allowedContentTypes = [UTType(filenameExtension: "apkg") ?? .data]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let titles = Dictionary(store.documents.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        do {
            let report = try AnkiPackage.export(cards, title: { titles[$0] ?? "문서" },
                                                images: Self.ankiImages, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            if report.skipped > 0 {
                let alert = NSAlert()
                alert.messageText = "카드 \(report.notes)장을 내보냈어요"
                alert.informativeText = "원본 PDF를 찾지 못한 그림 카드 \(report.skipped)장은 뺐어요."
                alert.runModal()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// 그림 카드의 앞·뒤를 PNG 로. 문제 카드는 문제 영역과 풀이 영역을 쓴다.
    private static func ankiImages(_ card: Card) -> (front: Data, back: Data)? {
        let cache = PageImageCache.shared
        if card.problem != nil, let rect = card.rect {
            guard let front = cache.region(docID: card.docID, page: card.page, rect: rect)?.pngData else { return nil }
            var back = front
            if let spec = card.problem, let page = spec.solutionPage, let solution = spec.solutionRect,
               let data = cache.region(docID: card.docID, page: page, rect: solution)?.pngData {
                back = data
            }
            return (front, back)
        }
        guard let front = cache.image(for: card, masked: true)?.pngData,
              let back = cache.image(for: card, masked: false)?.pngData else { return nil }
        return (front, back)
    }

    // MARK: 명령 팔레트

    @Published var showPalette = false

    /// tab: "study", "plan", "writing", "files", "data"
    func openSettings(tab: String? = nil) {
        if let tab { UserDefaults.standard.set(tab, forKey: "settingsTab") }
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    // MARK: 글자 인식 (스캔본)

    /// 글자 없는 페이지에 보이지 않는 글자층을 깔아 형광펜·검색·빈칸 카드가 되게 한다
    func recognizeText(_ controller: ReaderController) {
        guard importStatus == nil else {
            NSSound.beep()
            return
        }
        importStatus = "글자 인식 준비 중…"
        importCancel = { [weak controller] in controller?.ocrCancelled = true }
        Task { @MainActor in
            let count = await controller.recognizeText { message in
                self.importStatus = message
            }
            self.importStatus = nil
            self.importCancel = nil
            PageImageCache.shared.reset()
            // 아무것도 읽기 전에 그만뒀으면 알릴 게 없다
            if controller.ocrCancelled && count == 0 { return }
            let alert = NSAlert()
            if count > 0 {
                alert.messageText = "\(count)쪽에서 글자를 읽었어요"
                if controller.ocrCancelled { alert.messageText += " (중간에 멈춤)" }
                alert.informativeText = "이제 형광펜, 검색, 빈칸 카드를 쓸 수 있어요. 손글씨나 흐린 글자는 잘 안 읽힐 수 있어요. 바꾸기 전 파일은 데이터 폴더의 Backups에 남겨 뒀어요."
            } else if count == 0 {
                alert.messageText = "읽을 수 있는 글자를 찾지 못했어요"
                alert.informativeText = "그림이나 손글씨만 있는 페이지일 수 있어요. 이런 곳은 가리개(O)로 덮어서 카드를 만들어 보세요."
            } else {
                alert.alertStyle = .warning
                alert.messageText = "글자를 인식하지 못했어요"
                alert.informativeText = controller.saveError ?? "파일을 저장할 수 없어서 멈췄어요."
            }
            alert.runModal()
        }
    }

    // MARK: 튜토리얼

    /// 연습용 PDF 를 새로 만들어 열고 단계 안내를 시작한다
    func startTutorial() {
        let path = TutorialPDF.url.standardizedFileURL.path
        if let old = store.documents.first(where: { $0.path == path }) {
            remove(old)   // 이전 연습 기록·카드 정리 (열려 있으면 먼저 저장된 뒤 덮어쓴다)
        }
        guard let url = TutorialPDF.write() else { return }
        Tutorial.shared.begin()
        open(urls: [url])
        if let doc = store.documents.first(where: { $0.path == url.standardizedFileURL.path }) {
            store.updateDocument(doc.id) { $0.isPractice = true }
        }
    }

    // MARK: 복습

    /// minutes 를 주면 그 시간만 풀고 끝낸다 ("10분만"). 문서에서 시작하면 끝나고 그 문서로 돌아갈 수 있다.
    func startReview(docID: UUID? = nil, cardIDs: [UUID]? = nil, title: String? = nil,
                     minutes: Int? = nil, returnTo: UUID? = nil) {
        saveAll()
        var t = title ?? (docID.flatMap { store.document($0)?.title } ?? "전체 복습")
        if title == nil, let m = minutes { t += " (\(m)분만)" }
        review = ReviewRequest(title: t, docID: docID, cardIDs: cardIDs, minutes: minutes, returnTo: returnTo ?? docID)
        selection = .review
    }

    func startReview(folder: Folder) {
        saveAll()
        review = ReviewRequest(title: "\(folder.name) 복습", docID: nil, docIDs: store.docIDs(inFolder: folder.id), cardIDs: nil)
        selection = .review
    }

    /// 일정과 상관없이 카드를 풀어 본다 (시험 대비, 그날 틀린 카드 다시 보기 등)
    func startCram(cardIDs: [UUID], title: String, returnTo: UUID? = nil, pretest: Bool = false) {
        guard !cardIDs.isEmpty else { return }
        saveAll()
        review = ReviewRequest(title: title, docID: nil, cardIDs: cardIDs, cram: true, pretest: pretest,
                               returnTo: returnTo)
        selection = .review
    }

    func startCram(folder: Folder) {
        let ids = store.docIDs(inFolder: folder.id)
        let cards = store.cards.filter { ids.contains($0.docID) && !$0.isSuspended }.map(\.id)
        startCram(cardIDs: cards, title: "\(folder.name) 몰아보기")
    }

    /// 튜토리얼 연습 문서의 카드로 연습 복습 (기록·일정에 남지 않음)
    func startPracticeReview() {
        guard let doc = store.documents.first(where: { $0.practice }) else { return }
        startReview(docID: doc.id, title: "연습 복습")
    }

    func removePracticeDocuments() {
        for doc in store.documents where doc.practice { remove(doc) }
    }

    // MARK: 폴더

    func newFolder(moving docID: UUID? = nil) {
        folderDraft = FolderDraft(colorIndex: store.folders.count % Folder.palette.count, moveDocID: docID)
    }

    func editFolder(_ folder: Folder) {
        folderDraft = FolderDraft(folderID: folder.id, name: folder.name, colorIndex: folder.colorIndex,
                                  hasExam: folder.examDate != nil,
                                  examDate: folder.examDate ?? Date().addingTimeInterval(14 * 86_400),
                                  subject: folder.subject.flatMap(StudySubject.init(rawValue:)))
    }

    func saveFolder(_ draft: FolderDraft) {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let exam = draft.hasExam ? draft.examDate : nil
        if let id = draft.folderID {
            store.updateFolder(id) {
                $0.name = name
                $0.colorIndex = draft.colorIndex
                $0.examDate = exam
            }
            store.setSubject(draft.subject, forFolder: id)
        } else {
            let folder = store.addFolder(name: name, colorIndex: draft.colorIndex, examDate: exam)
            store.setSubject(draft.subject, forFolder: folder.id)
            if let doc = draft.moveDocID { store.moveDocument(doc, to: folder.id) }
            selection = .folder(folder.id)
        }
    }

    // MARK: 복습 화면에서 만든 질문

    /// 복습 화면에서 만든 질문 카드 — 그 페이지에 질문 칩도 같이 남긴다
    func addQuestion(docID: UUID, page: Int, question: String, answer: String) {
        guard let doc = store.document(docID), let c = controller(for: doc), c.pageCount > 0 else { return }
        let p = max(0, min(page, c.pageCount - 1))
        let box = c.document.page(at: p)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595, height: 842)
        let pending = PendingQuestion(pageIndex: p, point: CGPoint(x: box.minX + 36, y: box.maxY - 36))
        c.addQuestion(question, answer: answer, at: pending)
        c.flush()
    }

    func deleteFolder(_ folder: Folder) {
        let alert = NSAlert()
        alert.messageText = "\(folder.name) 폴더를 지울까요?"
        alert.informativeText = "안에 있던 문서와 카드는 지워지지 않고 폴더 밖으로 나와요."
        alert.addButton(withTitle: "폴더 지우기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if selection == .folder(folder.id) { selection = .home }
        store.removeFolder(folder.id)
    }

    /// 사이드바에서 끌어다 놓은 문서들을 폴더로 (nil 이면 폴더 밖으로)
    @discardableResult
    func moveDocuments(_ items: [String], to folderID: UUID?) -> Bool {
        let ids = items.compactMap { UUID(uuidString: $0) }.filter { store.document($0) != nil }
        guard !ids.isEmpty else { return false }
        for id in ids { store.moveDocument(id, to: folderID) }
        return true
    }

    // MARK: 전체 검색

    /// 검색 결과로 문서를 열고 그 낱말이 있는 곳으로 간다
    func open(docID: UUID, page: Int, highlight query: String) {
        selection = .document(docID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.controllers[docID]?.reveal(query: query, onPage: page)
        }
    }

    /// 복습 중 "원문에서 보기" — 맥락 복원: 기억은 그것을 배운 맥락과 함께 더 잘 떠오른다
    func jump(to card: Card) {
        selection = .document(card.docID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.controllers[card.docID]?.go(toPage: card.page, rect: card.rect)
        }
    }

    func saveAll() {
        for c in controllers.values { c.flush() }
        store.saveNow()
        PageImageCache.shared.reset()
    }
}

/// 폴더 만들기·고치기 창에서 쓰는 값
struct FolderDraft: Identifiable {
    let id = UUID()
    var folderID: UUID?
    var name: String = ""
    var colorIndex: Int = 0
    var hasExam = false
    var examDate = Date().addingTimeInterval(14 * 86_400)
    var moveDocID: UUID?
    /// 폴더 문서의 기본 과목
    var subject: StudySubject? = nil
}
