import AppKit
import PDFKit

/// PDF 가 아닌 파일을 공부용 PDF 로 바꿔 보관한다.
/// 원본은 건드리지 않고, 필기는 ~/Library/Application Support/Engram/Documents 의 PDF 에 쌓인다.
enum Importer {
    struct Group {
        let kind: ImportKind
        let urls: [URL]
        let title: String
    }

    static func isSupported(_ url: URL) -> Bool {
        ImportKind.of(url) != nil
    }

    /// 사진 여러 장은 한 문서로 묶고, 나머지는 파일마다 하나씩
    static func groups(for urls: [URL]) -> [Group] {
        var out: [Group] = []
        let images = urls
            .filter { ImportKind.of($0) == .images }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if let first = images.first {
            let name = first.deletingPathExtension().lastPathComponent
            out.append(Group(kind: .images, urls: images,
                             title: images.count > 1 ? "\(name) 외 \(images.count - 1)장" : name))
        }
        for url in urls {
            guard let kind = ImportKind.of(url), kind != .pdf, kind != .images else { continue }
            out.append(Group(kind: kind, urls: [url], title: url.deletingPathExtension().lastPathComponent))
        }
        return out
    }

    // MARK: 가져오기

    @MainActor
    static func importGroup(_ group: Group, progress: @escaping (String) -> Void) async throws -> DocumentRecord {
        progress("\(group.title) 가져오는 중…")
        await Task.yield()
        let doc = try await build(group, progress: progress)
        guard doc.pageCount > 0 else { throw ImportError.empty(group.title) }

        let id = UUID()
        let dest = Store.managedDirectory.appendingPathComponent("\(id.uuidString).pdf")
        guard doc.write(to: dest) else { throw ImportError.failed("저장하지 못했어요.") }

        let source = SourceInfo(kind: group.kind.rawValue,
                                files: group.urls.map { sourceFile($0) },
                                importedAt: Date(),
                                modified: newestModification(group.urls))
        return Store.shared.addImported(id: id, title: group.title, pdfURL: dest,
                                        pageCount: doc.pageCount, source: source)
    }

    @MainActor
    static func build(_ group: Group, progress: @escaping (String) -> Void) async throws -> PDFDocument {
        guard let url = group.urls.first else { throw ImportError.empty(group.title) }
        let name = url.lastPathComponent

        switch group.kind {
        case .pdf:
            guard let doc = PDFDocument(url: url) else { throw ImportError.unreadable(name) }
            return doc

        case .images:
            return try await ImageImporter.build(group.urls, progress: progress)

        case .plainText, .sourceCode:
            let text = try readText(url)
            return try paginate([TextPaginator.plainChapter(text, code: group.kind == .sourceCode)], name: name)

        case .markdown:
            let text = try readText(url)
            return try paginate([MarkdownRenderer.render(text, base: url.deletingLastPathComponent())], name: name)

        case .richText:
            // LibreOffice 가 있으면 페이지 모양이 원본에 더 가깝게 나온다
            if External.libreOffice != nil, ["doc", "docx", "odt"].contains(url.pathExtension.lowercased()) {
                progress("\(group.title) 변환 중…")
                if let doc = try? await External.convertWithLibreOffice(url) { return doc }
            }
            return try paginate([RichChapter(text: try loadRich(url))], name: name)

        case .web:
            return try paginate([RichChapter(text: try loadRich(url))], name: name)

        case .epub:
            return try await EPUBImporter.build(url, title: group.title, progress: progress)

        case .office:
            guard External.libreOffice != nil else {
                throw ImportError.needsLibreOffice(url.pathExtension.uppercased())
            }
            progress("\(group.title) 변환 중… (조금 걸려요)")
            return try await External.convertWithLibreOffice(url)

        case .iwork:
            progress("\(group.title) 변환 중… (조금 걸려요)")
            if let doc = try? await External.convertWithIWork(url) { return doc }
            if External.libreOffice != nil, let doc = try? await External.convertWithLibreOffice(url) { return doc }
            throw ImportError.needsApp(External.iWorkApp(for: url)?.name ?? "iWork")
        }
    }

    @MainActor
    private static func paginate(_ chapters: [RichChapter], name: String) throws -> PDFDocument {
        guard chapters.contains(where: { $0.text.length > 0 }) else { throw ImportError.empty(name) }
        guard let doc = TextPaginator.document(chapters) else { throw ImportError.failed("페이지를 만들지 못했어요.") }
        return doc
    }

    // MARK: 다시 가져오기

    /// 원본이 바뀌었을 때 새로 변환하고, 필기는 같은 페이지 번호로 옮긴다
    @MainActor
    static func reimport(_ record: DocumentRecord, progress: @escaping (String) -> Void) async throws -> (moved: Int, dropped: Int) {
        guard let source = record.source, let kind = ImportKind(rawValue: source.kind) else {
            throw ImportError.sourceMissing
        }
        let urls = Store.shared.sourceURLs(for: record)
        guard !urls.isEmpty, urls.count == source.files.count else { throw ImportError.sourceMissing }

        progress("\(record.title) 다시 가져오는 중…")
        await Task.yield()
        let fresh = try await build(Group(kind: kind, urls: urls, title: record.title), progress: progress)

        let dest = URL(fileURLWithPath: record.path)
        var result = (moved: 0, dropped: 0)
        if let old = PDFDocument(url: dest) {
            result = transplant(from: old, to: fresh)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = fm.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        guard fresh.write(to: temp) else { throw ImportError.failed("저장하지 못했어요.") }
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: dest)
        }

        var updated = source
        updated.files = urls.map { sourceFile($0) }
        updated.importedAt = Date()
        updated.modified = newestModification(urls)
        let count = fresh.pageCount
        Store.shared.updateDocument(record.id) {
            $0.source = updated
            $0.pageCount = count
            $0.lastPage = min($0.lastPage, max(count - 1, 0))
            $0.bookmark = try? dest.bookmarkData()
        }
        return result
    }

    /// Engram 이 만든 필기(태그 달린 주석)와 펜 획만 옮긴다. 원본에서 온 링크 같은 건 새 파일 것을 쓴다.
    static func transplant(from old: PDFDocument, to fresh: PDFDocument) -> (moved: Int, dropped: Int) {
        var moved = 0, dropped = 0
        for i in 0..<old.pageCount {
            guard let page = old.page(at: i) else { continue }
            let notes = page.annotations.filter { EngramTag($0.userName) != nil || $0.type == "Ink" }
            guard !notes.isEmpty else { continue }
            guard let target = fresh.page(at: i) else {
                dropped += notes.count
                continue
            }
            for annotation in notes {
                page.removeAnnotation(annotation)
                target.addAnnotation(annotation)
                moved += 1
            }
        }
        return (moved, dropped)
    }

    // MARK: 도우미

    static func sourceFile(_ url: URL) -> SourceFile {
        SourceFile(path: url.standardizedFileURL.path, bookmark: try? url.bookmarkData())
    }

    static func newestModification(_ urls: [URL]) -> Date? {
        urls.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    /// UTF-8 이 아니면 한국어 옛 인코딩(CP949) 등을 알아서 찾아 읽는다
    static func readText(_ url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url) else { throw ImportError.unreadable(url.lastPathComponent) }
        if var text = String(data: data, encoding: .utf8) {
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            return text
        }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        var converted: NSString?
        var lossy: ObjCBool = false
        let found = NSString.stringEncoding(
            for: data,
            encodingOptions: [.suggestedEncodingsKey: [cp949.rawValue, String.Encoding.utf16.rawValue]],
            convertedString: &converted,
            usedLossyConversion: &lossy)
        if found != 0, let converted { return converted as String }
        if let text = String(data: data, encoding: cp949) { return text }
        return String(decoding: data, as: UTF8.self)
    }

    /// Word·RTF·HTML 처럼 macOS 가 직접 읽을 수 있는 서식 있는 문서
    @MainActor
    static func loadRich(_ url: URL, as forcedType: NSAttributedString.DocumentType? = nil) throws -> NSAttributedString {
        let types: [String: NSAttributedString.DocumentType] = [
            "rtf": .rtf, "rtfd": .rtfd, "doc": .docFormat, "docx": .officeOpenXML, "odt": .openDocument,
            "html": .html, "htm": .html, "xhtml": .html, "webarchive": .webArchive,
        ]
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        if let type = forcedType ?? types[url.pathExtension.lowercased()] {
            options[.documentType] = type
        }
        var result: NSAttributedString?
        inLightAppearance {
            result = try? NSAttributedString(url: url, options: options, documentAttributes: nil)
        }
        guard let result else { throw ImportError.unreadable(url.lastPathComponent) }
        return result
    }
}
