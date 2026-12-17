import EngramCore
import EngramLibrary
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// 설정 › Anki: 덱(.apkg) 가져오기와 모든 카드를 덱으로 내보내기
struct PadAnkiSection: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: CloudSync
    @State private var importing = false
    @State private var picked: [URL] = []
    @State private var asking = false
    @State private var working = false
    @State private var made: URL?
    @State private var message: String?

    private static let apkg = UTType(filenameExtension: "apkg") ?? .data

    var body: some View {
        Section {
            Button("Anki 덱 가져오기…") { importing = true }
                .disabled(working)
            Button {
                export()
            } label: {
                HStack {
                    Text("모든 카드를 Anki 덱으로 만들기")
                    Spacer()
                    if working { ProgressView() }
                }
            }
            .disabled(working || store.realCards.isEmpty)
            if let made {
                ShareLink(item: made) {
                    Label("Anki 덱 저장·보내기", systemImage: "square.and.arrow.up")
                }
            }
        } header: {
            Text("Anki")
        } footer: {
            Text("가져오면 덱마다 카드 목록 PDF가 하나씩 생겨요. 글자만 옮기고 그림·소리는 빼요. Anki 2.1.50 이후에 만든 덱은 Anki에서 내보낼 때 '이전 버전의 Anki 지원'을 켜 주세요.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [Self.apkg], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls) where !urls.isEmpty:
                picked = urls
                asking = true
            case .failure(let error):
                message = error.localizedDescription
            default:
                break
            }
        }
        .confirmationDialog("Anki에서 복습하던 일정을 이어 갈까요?", isPresented: $asking, titleVisibility: .visible) {
            Button("일정 이어 가기") { importPicked(keep: true) }
            Button("새 카드로 시작") { importPicked(keep: false) }
            Button("취소", role: .cancel) { picked = [] }
        }
        .alert("Anki", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func importPicked(keep: Bool) {
        let urls = picked
        picked = []
        working = true
        let folder = AnkiPackage.documentsFolder(store)
        Task { @MainActor in
            var cards = 0, docs = 0, scheduled = 0, media = 0
            var failures: [String] = []
            for url in urls {
                do {
                    try AnkiPackage.checkNotImported(url, in: store)
                    // 덱 읽기와 PDF 만들기는 뒤에서 (카드가 수만 장이면 몇 초 걸린다)
                    let prepared = try await Task.detached(priority: .userInitiated) { () throws -> AnkiPackage.Prepared in
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        return try AnkiPackage.prepare(url, folder: folder, keepSchedule: keep)
                    }.value
                    let r = AnkiPackage.commit(prepared, into: store)
                    cards += r.cards
                    docs += r.documents.count
                    scheduled += r.scheduled
                    media += r.withMedia
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            working = false
            if cards > 0 { sync.syncSoon() }
            var lines: [String] = []
            if cards > 0 {
                lines.append("카드 \(cards)장, 문서 \(docs)개를 가져왔어요.")
                if keep { lines.append("Anki 일정을 이어 간 카드 \(scheduled)장") }
                if media > 0 { lines.append("그림·소리가 있던 카드 \(media)장은 글자만 가져왔어요.") }
            }
            message = (lines + failures).joined(separator: "\n")
        }
    }

    private func export() {
        working = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Anki", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Engram 카드.apkg")
        let titles = Dictionary(store.documents.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        do {
            let report = try AnkiPackage.export(store.realCards, title: { titles[$0] ?? "문서" },
                                                images: PadAnkiImages.pictures, to: url)
            made = url
            if report.skipped > 0 {
                message = "카드 \(report.notes)장을 담았어요. 원본 PDF를 찾지 못한 그림 카드 \(report.skipped)장은 뺐어요."
            }
        } catch {
            made = nil
            message = error.localizedDescription
        }
        working = false
    }
}

/// Anki 로 내보낼 그림 카드의 앞·뒤 그림 (PNG)
enum PadAnkiImages {
    static func pictures(_ card: Card) -> (front: Data, back: Data)? {
        guard let rect = card.rect else { return nil }
        if let spec = card.problem {
            guard let front = PadPageImages.region(docID: card.docID, page: card.page, rect: rect)?.pngData() else {
                return nil
            }
            var back = front
            if let page = spec.solutionPage, let solution = spec.solutionRect,
               let data = PadPageImages.region(docID: card.docID, page: page, rect: solution)?.pngData() {
                back = data
            }
            return (front, back)
        }
        guard let page = PageSnippet.page(card.docID, index: card.page) else { return nil }
        let box = page.bounds(for: .cropBox)
        let area = SketchRegion.area(card: rect, page: box, padding: 60)
        guard let front = PageSnippet.render(page, area: area, mask: rect)?.pngData(),
              let back = PageSnippet.render(page, area: area, mask: nil)?.pngData() else { return nil }
        return (front, back)
    }
}
