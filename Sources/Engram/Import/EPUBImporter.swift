import AppKit
import PDFKit

/// EPUB 전자책: 장마다 새 페이지에서 시작하고, 책의 목차를 PDF 목차로 옮긴다.
enum EPUBImporter {
    private struct Item {
        let url: URL
        let type: String
        let properties: String
    }

    @MainActor
    static func build(_ url: URL, title: String, progress: @escaping (String) -> Void) async throws -> PDFDocument {
        let work = try External.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        try await External.unzip(url, to: work)

        let name = url.lastPathComponent
        let containerURL = work.appendingPathComponent("META-INF/container.xml")
        guard let container = try? XMLDocument(contentsOf: containerURL, options: []),
              let rootPath = (try? container.nodes(forXPath: "//*[local-name()='rootfile']/@full-path"))?.first?.stringValue
        else { throw ImportError.unreadable(name) }

        let opfURL = work.appendingPathComponent(rootPath)
        guard let opf = try? XMLDocument(contentsOf: opfURL, options: []) else { throw ImportError.unreadable(name) }
        let opfDir = opfURL.deletingLastPathComponent()

        var manifest: [String: Item] = [:]
        for node in (try? opf.nodes(forXPath: "//*[local-name()='manifest']/*[local-name()='item']")) ?? [] {
            guard let element = node as? XMLElement,
                  let id = element.attribute(forName: "id")?.stringValue,
                  let href = element.attribute(forName: "href")?.stringValue else { continue }
            manifest[id] = Item(url: resolve(href, from: opfDir),
                                type: element.attribute(forName: "media-type")?.stringValue ?? "",
                                properties: element.attribute(forName: "properties")?.stringValue ?? "")
        }
        let spine = ((try? opf.nodes(forXPath: "//*[local-name()='spine']/*[local-name()='itemref']/@idref")) ?? [])
            .compactMap { $0.stringValue }
        let titles = tocTitles(Array(manifest.values))

        var chapters: [RichChapter] = []
        for (n, id) in spine.enumerated() {
            guard let item = manifest[id], item.type.contains("html") else { continue }
            progress("\(title) 가져오는 중… (\(n + 1)/\(spine.count))")
            await Task.yield()
            guard let text = try? Importer.loadRich(item.url, as: .html) else { continue }
            let plain = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if plain.isEmpty && !hasAttachment(text) { continue }
            let heading = titles[item.url.path] ?? firstLine(plain) ?? "\(chapters.count + 1)"
            chapters.append(RichChapter(text: text, marks: [OutlineMark(title: heading, level: 0, location: 0)]))
        }
        guard !chapters.isEmpty else { throw ImportError.empty(name) }

        progress("\(title) 페이지 나누는 중…")
        await Task.yield()
        guard let doc = TextPaginator.document(chapters) else { throw ImportError.failed("페이지를 만들지 못했어요.") }
        return doc
    }

    private static func resolve(_ href: String, from dir: URL) -> URL {
        let clean = href.components(separatedBy: "#").first ?? href
        let decoded = clean.removingPercentEncoding ?? clean
        return dir.appendingPathComponent(decoded).standardizedFileURL
    }

    /// EPUB3 목차(nav) 또는 EPUB2 목차(toc.ncx)에서 파일별 제목을 찾는다
    private static func tocTitles(_ items: [Item]) -> [String: String] {
        var out: [String: String] = [:]
        func add(_ href: String, _ title: String, base: URL) {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            let key = EPUBImporter.resolve(href, from: base).path
            if out[key] == nil { out[key] = t }
        }
        for item in items {
            let base = item.url.deletingLastPathComponent()
            if item.properties.contains("nav"),
               let doc = try? XMLDocument(contentsOf: item.url, options: [.documentTidyXML]) {
                for node in (try? doc.nodes(forXPath: "//*[local-name()='nav']//*[local-name()='a']")) ?? [] {
                    guard let element = node as? XMLElement,
                          let href = element.attribute(forName: "href")?.stringValue else { continue }
                    add(href, element.stringValue ?? "", base: base)
                }
            } else if item.type == "application/x-dtbncx+xml",
                      let doc = try? XMLDocument(contentsOf: item.url, options: []) {
                for node in (try? doc.nodes(forXPath: "//*[local-name()='navPoint']")) ?? [] {
                    let label = (try? node.nodes(forXPath: "./*[local-name()='navLabel']/*[local-name()='text']"))?.first?.stringValue ?? ""
                    let src = (try? node.nodes(forXPath: "./*[local-name()='content']/@src"))?.first?.stringValue ?? ""
                    if !src.isEmpty { add(src, label, base: base) }
                }
            }
        }
        return out
    }

    private static func firstLine(_ text: String) -> String? {
        guard let line = text.split(whereSeparator: { $0.isNewline }).first else { return nil }
        let t = String(line.prefix(60)).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private static func hasAttachment(_ s: NSAttributedString) -> Bool {
        var found = false
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length), options: []) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }
}
