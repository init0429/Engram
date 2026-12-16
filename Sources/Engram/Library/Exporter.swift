import AppKit
import PDFKit
import UniformTypeIdentifiers

/// 학습 기록을 밖으로 — Markdown 학습 노트, Anki 로 가져올 수 있는 CSV.
enum Exporter {

    // MARK: Markdown 학습 노트

    static func markdown(record: DocumentRecord, document: PDFDocument, cards: [Card]) -> String {
        var lines: [String] = []
        lines.append("# \(record.title)")
        lines.append("")
        lines.append("> \(Date().formatted(date: .long, time: .omitted))에 Engram에서 내보냄. 카드 \(cards.count)장, 공부한 시간 \(formatDuration(record.totalSeconds))")

        var confusions: [(page: Int, text: String)] = []
        // 빈칸 카드가 있으면 칠한 글자를 카드에서 가져온다 (영역으로 글자를 다시 뽑으면 옆 줄이 섞일 수 있음)
        var cardByID: [UUID: Card] = [:]
        for c in cards { cardByID[c.id] = c }

        struct Entry {
            var tag: EngramTag
            var text: String
            var contents: String?
        }

        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }

            var entries: [UUID: Entry] = [:]
            var order: [UUID] = []

            for a in page.annotations {
                guard let tag = EngramTag(a.userName) else { continue }
                let text: String
                switch tag.kind {
                case .highlight:
                    text = TextContext.normalize(page.selection(for: a.bounds)?.string ?? "")
                case .question, .occlusion, .problem:
                    text = ""
                }
                if entries[tag.id] != nil {
                    if !text.isEmpty { entries[tag.id]?.text += " " + text }
                } else {
                    entries[tag.id] = Entry(tag: tag, text: text, contents: a.contents)
                    order.append(tag.id)
                }
            }

            let summary = record.pageSummaries[i]?.trimmingCharacters(in: .whitespacesAndNewlines)
            if (summary ?? "").isEmpty && order.isEmpty { continue }

            lines.append("")
            lines.append("## p.\(i + 1)")
            if let summary, !summary.isEmpty {
                lines.append("")
                lines.append("**한 줄 정리:** \(summary)")
            }
            lines.append("")
            for id in order {
                guard let e = entries[id] else { continue }
                switch e.tag.kind {
                case .highlight:
                    let mark = e.tag.mark ?? .key
                    let text = cardByID[id].map { $0.answer } ?? e.text
                    lines.append("- **\(mark.label)** \(text)")
                    if mark == .confusion { confusions.append((i, text)) }
                case .question:
                    let note = ReaderController.parseNote(e.contents)
                    lines.append("- **Q.** \(note.question)")
                    if !note.answer.isEmpty {
                        lines.append("  - **A.** \(note.answer.replacingOccurrences(of: "\n", with: " "))")
                    }
                case .occlusion:
                    lines.append("- 가리개 카드")
                case .problem:
                    let spec = cardByID[id]?.problem
                    var line = "- **문제**"
                    if let topic = spec?.topic, !topic.isEmpty { line += " (\(topic))" }
                    if let spec { line += " 정답: \(spec.answerText)" }
                    lines.append(line)
                }
            }
        }

        if !confusions.isEmpty {
            lines.append("")
            lines.append("---")
            lines.append("")
            lines.append("## 헷갈렸던 곳")
            lines.append("")
            for c in confusions { lines.append("- [ ] p.\(c.page + 1): \(c.text)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Anki CSV

    /// 텍스트로 옮길 수 있는 카드만 (가리개·이미지 빈칸 카드는 건너뜀)
    static func ankiCSV(cards: [Card], titleFor: (UUID) -> String) -> (text: String, exported: Int, skipped: Int) {
        var out = "#separator:Comma\n#html:true\n#columns:Front,Back,Tags\n#tags column:3\n"
        var exported = 0, skipped = 0
        for c in cards {
            let front: String, back: String
            switch c.kind {
            case .question:
                front = html(c.prompt)
                back = html(c.answer)
            case .cloze where c.hasTextCloze:
                guard let r = c.prompt.range(of: c.answer) else { skipped += 1; continue }
                let before = html(String(c.prompt[..<r.lowerBound]))
                let after = html(String(c.prompt[r.upperBound...]))
                front = before + "<b>[...]</b>" + after
                back = before + "<b>" + html(c.answer) + "</b>" + after
            default:
                skipped += 1
                continue
            }
            let tag = "Engram " + titleFor(c.docID).replacingOccurrences(of: " ", with: "_")
            out += [front, back, tag].map(csvField).joined(separator: ",") + "\n"
            exported += 1
        }
        return (out, exported, skipped)
    }

    private static func html(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    private static func csvField(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: 저장

    static func save(_ text: String, name: String, type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}
