import AppKit
import PDFKit
import SwiftUI

/// 모든 문서의 본문을 한꺼번에 찾는다.
/// 상태(@Published)는 메인 스레드에서만 바꾸므로 백그라운드 작업이 이 객체를 들고 있어도 안전하다.
final class LibrarySearch: ObservableObject, @unchecked Sendable {
    struct Hit: Identifiable, Sendable {
        let id = UUID()
        let docID: UUID
        let page: Int
        let before: String
        let match: String
        let after: String
    }

    struct DocHits: Identifiable {
        let id: UUID
        let hits: [Hit]
    }

    @Published var query = ""
    @Published private(set) var hits: [Hit] = []
    @Published private(set) var running = false
    @Published private(set) var searchedQuery = ""
    private var task: Task<Void, Never>?

    func run() {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        hits = []
        searchedQuery = q
        guard !q.isEmpty else {
            running = false
            return
        }
        let store = Store.shared
        let targets: [(UUID, URL)] = store.documents.compactMap { doc in
            store.resolvedURL(for: doc).map { (doc.id, $0) }
        }
        running = true
        task = Task.detached(priority: .userInitiated) { [self] in
            for (id, url) in targets {
                if Task.isCancelled { return }
                let found = LibrarySearch.search(url: url, docID: id, query: q)
                if !found.isEmpty {
                    await MainActor.run { self.deliver(found, for: q) }
                }
            }
            await MainActor.run { self.finish(q) }
        }
    }

    /// 메인 스레드에서만 부른다. 그 사이 검색어가 바뀌었으면 옛 결과는 버린다.
    private func deliver(_ found: [Hit], for q: String) {
        guard q == searchedQuery else { return }
        hits.append(contentsOf: found)
    }

    private func finish(_ q: String) {
        guard q == searchedQuery else { return }
        running = false
    }

    private static func search(url: URL, docID: UUID, query: String) -> [Hit] {
        guard let doc = PDFDocument(url: url) else { return [] }
        var out: [Hit] = []
        for selection in doc.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive]).prefix(40) {
            guard let page = selection.pages.first else { continue }
            let index = doc.index(for: page)
            let text = (page.string ?? "") as NSString
            let range = selection.range(at: 0, on: page)
            guard range.location != NSNotFound, NSMaxRange(range) <= text.length else {
                out.append(Hit(docID: docID, page: index, before: "", match: selection.string ?? query, after: ""))
                continue
            }
            let start = max(0, range.location - 50)
            let end = min(text.length, NSMaxRange(range) + 70)
            let before = text.substring(with: NSRange(location: start, length: range.location - start))
            let after = text.substring(with: NSRange(location: NSMaxRange(range), length: end - NSMaxRange(range)))
            out.append(Hit(docID: docID, page: index,
                           before: (start > 0 ? "…" : "") + TextContext.normalize(before) + " ",
                           match: text.substring(with: range),
                           after: " " + TextContext.normalize(after) + (end < text.length ? "…" : "")))
        }
        return out
    }
}

struct GlobalSearchView: View {
    @ObservedObject var search: LibrarySearch
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("모든 문서와 카드에서 찾기", text: $search.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { search.run() }
                if search.running {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(16)
            Divider()
            results
        }
        .navigationTitle("전체 검색")
        .onAppear { focused = true }
    }

    /// 사이드바 순서대로 문서별로 묶는다
    private var groups: [LibrarySearch.DocHits] {
        var order: [UUID: Int] = [:]
        for (i, doc) in store.documents.enumerated() { order[doc.id] = i }
        var buckets: [UUID: [LibrarySearch.Hit]] = [:]
        for hit in search.hits { buckets[hit.docID, default: []].append(hit) }
        return buckets
            .map { LibrarySearch.DocHits(id: $0.key, hits: $0.value) }
            .sorted { (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max) }
    }

    @ViewBuilder
    private var results: some View {
        let q = search.searchedQuery
        let cardHits = q.isEmpty ? [] : store.realCards.filter {
            $0.prompt.localizedCaseInsensitiveContains(q) || $0.answer.localizedCaseInsensitiveContains(q)
        }
        if q.isEmpty {
            ContentUnavailableView("찾을 말을 입력하고 ↩를 누르세요", systemImage: "text.magnifyingglass",
                                   description: Text("열어 둔 모든 문서의 본문과 카드에서 찾아요. 사진도 글자 인식을 했다면 찾을 수 있어요."))
        } else if search.hits.isEmpty && cardHits.isEmpty && !search.running {
            ContentUnavailableView.search(text: q)
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.hits) { hit in
                            Button {
                                app.open(docID: hit.docID, page: hit.page, highlight: q)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text("p.\(hit.page + 1)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .leading)
                                    (Text(hit.before) + Text(hit.match).bold().foregroundColor(.accentColor) + Text(hit.after))
                                        .lineLimit(2)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Label(store.document(group.id)?.title ?? "문서", systemImage: store.document(group.id)?.importKind.symbol ?? "doc")
                    }
                }
                if !cardHits.isEmpty {
                    Section("카드 \(cardHits.count)") {
                        ForEach(cardHits.prefix(50)) { card in
                            Button {
                                app.jump(to: card)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: card.symbol)
                                        .foregroundStyle(Color(nsColor: card.tint))
                                        .frame(width: 18)
                                    Text(card.summary).lineLimit(1)
                                    Spacer()
                                    Text(store.document(card.docID)?.title ?? "")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
