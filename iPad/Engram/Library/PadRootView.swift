import EngramCore
import EngramLibrary
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// 왼쪽: 복습 / 문서 목록. 오른쪽: 고른 화면.
struct PadRootView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: CloudSync

    enum Destination: Hashable {
        case review
        case document(UUID)
    }

    @State private var selection: Destination? = .review
    @State private var importing = false
    @State private var showSettings = false
    @State private var importError: String?

    private var documents: [DocumentRecord] {
        let rank = ReviewQueue.documentRank(store)
        return store.documents.filter { !$0.practice }
            .sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    NavigationLink(value: Destination.review) {
                        Label {
                            HStack {
                                Text("복습")
                                Spacer()
                                let due = store.dueCount()
                                if due > 0 {
                                    Text("\(due)").foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        } icon: {
                            Image(systemName: "rectangle.stack")
                        }
                    }
                }
                Section("문서") {
                    if documents.isEmpty {
                        Text("오른쪽 위 + 로 PDF를 가져오세요. iCloud를 켜 두면 맥에서 연 문서도 여기 보여요.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(documents) { doc in
                        NavigationLink(value: Destination.document(doc.id)) {
                            PadDocRow(doc: doc, cards: store.cards(docID: doc.id).count)
                        }
                    }
                    .onDelete { offsets in
                        let docs = offsets.map { documents[$0] }
                        for doc in docs {
                            // 앱 안에 복사해 둔 PDF 도 치운다 (iCloud 사본은 동기화가 치운다)
                            if !doc.path.isEmpty, doc.path.hasPrefix(Store.managedDirectory.path) {
                                try? FileManager.default.removeItem(atPath: doc.path)
                            }
                            store.removeDocument(doc.id)
                        }
                    }
                }
            }
            .navigationTitle("Engram")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        importing = true
                    } label: {
                        Label("PDF 가져오기", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        PadSyncBadge(state: sync.state)
                        Spacer()
                        Button {
                            showSettings = true
                        } label: {
                            Label("설정", systemImage: "gearshape")
                        }
                    }
                }
            }
        } detail: {
            NavigationStack {
                switch selection {
                case .document(let id):
                    if let doc = store.document(id) {
                        PadReaderScreen(doc: doc).id(id)
                    } else {
                        ContentUnavailableView("문서를 찾을 수 없어요", systemImage: "doc")
                    }
                case .review, nil:
                    PadReviewView()
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                var last: UUID?
                for url in urls {
                    do {
                        last = try PadImporter.importPDF(url, store: store, sync: sync).id
                    } catch {
                        importError = error.localizedDescription
                    }
                }
                if let last { selection = .document(last) }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showSettings) {
            PadSettingsView()
        }
        .alert("가져오지 못했어요", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }
}

struct PadDocRow: View {
    let doc: DocumentRecord
    let cards: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(doc.title).lineLimit(2)
            HStack(spacing: 8) {
                Text("\(doc.pageCount)쪽")
                if cards > 0 { Text("카드 \(cards)장") }
                if doc.lastPage > 0 { Text("\(Int(doc.progress * 100))% 읽음") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct PadSyncBadge: View {
    let state: CloudSync.State

    var body: some View {
        Label(text, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var text: String {
        switch state {
        case .notConfigured: return "iCloud 설정 전"
        case .unavailable: return "iCloud 꺼짐"
        case .off: return "동기화 꺼짐"
        case .syncing: return "맞추는 중…"
        case .synced: return "iCloud와 맞춤"
        case .failed: return "동기화 문제"
        }
    }

    private var symbol: String {
        switch state {
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .synced: return "checkmark.icloud"
        case .failed: return "exclamationmark.icloud"
        default: return "icloud.slash"
        }
    }
}

/// PDF 를 라이브러리로 가져온다. iCloud 를 쓰면 iCloud 의 Engram 폴더에, 아니면 앱 안에 복사한다.
enum PadImporter {
    enum Failure: LocalizedError {
        case unreadable(String)
        case copy(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "‘\(name)’ 을 PDF로 읽을 수 없어요. 잠긴 PDF인지 확인해 주세요."
            case .copy(let name): return "‘\(name)’ 을 복사하지 못했어요."
            }
        }
    }

    static func importPDF(_ url: URL, store: Store, sync: CloudSync) throws -> DocumentRecord {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else { throw Failure.unreadable(name) }
        let id = UUID()
        let title = url.deletingPathExtension().lastPathComponent
        if let dest = sync.newLibraryPDFURL(for: id) {
            guard CloudSync.coordinatedCopy(from: url, to: dest, date: nil) else { throw Failure.copy(name) }
            let record = store.addDocument(id: id, title: title, path: "", pageCount: pdf.pageCount)
            sync.syncSoon()
            return record
        }
        let dest = Store.managedDirectory.appendingPathComponent(id.uuidString + ".pdf")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            throw Failure.copy(name)
        }
        return store.addDocument(id: id, title: title, path: dest.path, pageCount: pdf.pageCount)
    }
}

struct PadSettingsView: View {
    @EnvironmentObject private var sync: CloudSync
    @EnvironmentObject private var settings: StudySettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("iCloud로 맥과 맞추기", isOn: $sync.enabled)
                        .disabled(sync.state == .notConfigured)
                    LabeledContent("상태") { PadSyncBadge(state: sync.state) }
                    if !sync.otherDevices.isEmpty {
                        LabeledContent("함께 쓰는 기기", value: sync.otherDevices.joined(separator: ", "))
                    }
                    if sync.root != nil {
                        Button("지금 맞추기") { sync.syncNow() }
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("문서 목록, 필기한 PDF, 카드, 복습 기록을 같은 Apple 계정의 맥과 함께 써요. 같은 PDF를 두 기기에서 고치면 나중에 고친 쪽을 쓰고 다른 쪽은 백업해 둬요.")
                }
                Section("복습") {
                    VStack(alignment: .leading) {
                        Text("목표 기억률 \(Int((settings.retention * 100).rounded()))%")
                        Slider(value: $settings.retention, in: 0.8...0.95, step: 0.01)
                    }
                    Stepper("하루 새 카드 \(settings.newPerDay == 0 ? "제한 없음" : "\(settings.newPerDay)장")",
                            value: $settings.newPerDay, in: 0...200, step: 5)
                    Toggle("두 버튼으로 평가 (다시 / 알았어요)", isOn: $settings.twoButtons)
                }
            }
            .navigationTitle("설정")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }
}
