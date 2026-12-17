import AppKit
import SwiftUI

/// ⌘K — 명령·문서·카드를 한 입력창에서. 손을 키보드에서 떼지 않고 어디든 간다.
struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let symbol: String
    let action: () -> Void
}

struct CommandPalette: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool

    private var commands: [PaletteItem] {
        var list: [PaletteItem] = [
            PaletteItem(id: "c.review", title: "복습 시작", subtitle: "\(store.dueCount())장    ⌘⇧R",
                        symbol: "rectangle.stack") { app.startReview() },
            PaletteItem(id: "c.review10", title: "10분만 복습", subtitle: "시간이 없을 때",
                        symbol: "timer") { app.startReview(minutes: 10) },
            PaletteItem(id: "c.home", title: "홈", subtitle: "⌘0", symbol: "house") { app.selection = .home },
            PaletteItem(id: "c.cards", title: "카드 보관함", subtitle: "전체 \(store.cards.count)장",
                        symbol: "square.stack.3d.up") { app.selection = .cards },
            PaletteItem(id: "c.search", title: "전체 검색", subtitle: "모든 문서와 카드에서 찾기  ⇧⌘F",
                        symbol: "magnifyingglass") { app.selection = .search },
            PaletteItem(id: "c.folder", title: "새 폴더…", subtitle: "⇧⌘N", symbol: "folder.badge.plus") { app.newFolder() },
            PaletteItem(id: "c.open", title: "파일 열기…", subtitle: "⌘O", symbol: "doc.badge.plus") { app.presentOpenPanel() },
            PaletteItem(id: "c.anki.import", title: "Anki 덱 가져오기…", subtitle: ".apkg 파일",
                        symbol: "square.and.arrow.down") { app.presentAnkiImport() },
            PaletteItem(id: "c.anki.export", title: "모든 카드 내보내기 (Anki 덱)…", subtitle: ".apkg, 그림 카드 포함",
                        symbol: "square.and.arrow.up") { app.exportAnkiPackage() },
            PaletteItem(id: "c.export.all", title: "모든 카드 내보내기 (Anki CSV)…", subtitle: nil,
                        symbol: "square.and.arrow.up") { app.exportCards() },
            PaletteItem(id: "c.settings", title: "설정", subtitle: "⌘,",
                        symbol: "gearshape") { app.openSettings() },
            PaletteItem(id: "c.tutorial", title: "튜토리얼 다시 하기", subtitle: nil,
                        symbol: "graduationcap") { app.startTutorial() },
        ]

        if case .document(let id)? = app.selection, let c = app.existingController(id) {
            list.insert(contentsOf: [
                PaletteItem(id: "r.recall", title: c.recallMode ? "가리기 모드 끄기" : "가리기 모드 켜기",
                            subtitle: "R", symbol: "eye.slash") { c.recallMode.toggle() },
                PaletteItem(id: "r.hide", title: "모두 다시 가리기", subtitle: "⇧R",
                            symbol: "arrow.counterclockwise") { c.hideAll() },
                PaletteItem(id: "r.review", title: "이 문서 복습", subtitle: "\(store.dueCount(docID: id))장",
                            symbol: "rectangle.stack.badge.play") { app.startReview(docID: id) },
                PaletteItem(id: "r.focus", title: "25분 집중 시작", subtitle: "끝나면 퀴즈",
                            symbol: "timer") { c.startFocus(minutes: 25) },
                PaletteItem(id: "r.grid", title: "모눈 페이지 끼워 넣기", subtitle: "현재 페이지 뒤",
                            symbol: "squareshape.split.3x3") { c.insertNotePage(.grid) },
                PaletteItem(id: "r.notes", title: "학습 노트 내보내기 (Markdown)…", subtitle: c.title,
                            symbol: "doc.text") { app.exportNotes(docID: id) },
            ], at: 1)
            if c.pageWithoutText {
                list.insert(PaletteItem(id: "r.ocr", title: "글자 인식하기", subtitle: "스캔본에서 형광펜·검색 쓰기",
                                        symbol: "text.viewfinder") { app.recognizeText(c) }, at: 1)
            }
        }
        return list
    }

    private var documents: [PaletteItem] {
        let folders = store.folders.map { folder in
            PaletteItem(id: "f.\(folder.id)", title: folder.name,
                        subtitle: "폴더" + (folder.ddayLabel.map { "    \($0)" } ?? ""), symbol: "folder") {
                app.selection = .folder(folder.id)
            }
        }
        return folders + store.documents.map { doc in
            PaletteItem(id: "d.\(doc.id)", title: doc.title,
                        subtitle: "문서    p.\(doc.lastPage + 1)/\(doc.pageCount)", symbol: "doc.richtext") {
                app.selection = .document(doc.id)
            }
        }
    }

    private func cards(matching q: String) -> [PaletteItem] {
        store.cards
            .filter { $0.prompt.lowercased().contains(q) || $0.answer.lowercased().contains(q) }
            .prefix(25)
            .map { card in
                let doc = store.document(card.docID)?.title ?? "문서"
                return PaletteItem(id: "k.\(card.id)", title: card.summary,
                                   subtitle: "\(card.kindLabel) 카드, \(doc) p.\(card.page + 1)", symbol: card.symbol) {
                    app.jump(to: card)
                }
            }
    }

    private var results: [PaletteItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return commands + documents }
        let match: (PaletteItem) -> Bool = { item in
            item.title.lowercased().contains(q) || (item.subtitle?.lowercased().contains(q) ?? false)
        }
        return (commands + documents).filter(match) + cards(matching: q)
    }

    var body: some View {
        let items = Array(results.prefix(60))
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("명령이나 문서, 카드 검색", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { if let first = items.first { run(first) } }
                Text("esc")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
            .padding(16)

            Divider()

            if items.isEmpty {
                Text("찾는 게 없어요")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            Button {
                                run(item)
                            } label: {
                                row(item, primary: index == 0)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 380)
            }

            HStack {
                Text("↩ 누르면 맨 위 항목 실행")
                Spacer()
                Text("⌘K")
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Button("", action: { dismiss() })
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
        }
        .frame(width: 580)
        .onAppear { focused = true }
    }

    private func row(_ item: PaletteItem, primary: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .frame(width: 22)
                .foregroundStyle(primary ? Color.white : Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .lineLimit(1)
                    .foregroundStyle(primary ? Color.white : Color.primary)
                if let s = item.subtitle {
                    Text(s)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(primary ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            Spacer()
            if primary {
                Text("↩").foregroundStyle(Color.white.opacity(0.85))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(primary ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
    }

    private func run(_ item: PaletteItem) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { item.action() }
    }
}
