import EngramCore
import EngramLibrary
import SwiftUI
import UniformTypeIdentifiers

/// 설정 › 백업: 전체 백업 파일 만들기(파일 앱에 저장하거나 보내기), 백업에서 되살리기, 자동 백업으로 되돌리기
struct PadBackupSection: View {
    /// 되살린 뒤 열린 문서를 닫으라고 알린다
    static let libraryReplaced = Notification.Name("EngramPadLibraryReplaced")

    @EnvironmentObject private var store: Store
    @State private var autos: [LibraryBackup.AutoBackup] = []
    @State private var working = false
    @State private var made: URL?
    @State private var importing = false
    @State private var pending: Pending?
    @State private var message: String?

    struct Pending: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let run: () throws -> LibraryBackup.RestoreReport
        let done: () -> Void
    }

    var body: some View {
        Section {
            Button {
                makeBackup()
            } label: {
                HStack {
                    Text("전체 백업 만들기")
                    Spacer()
                    if working { ProgressView() }
                }
            }
            .disabled(working)
            if let made {
                ShareLink(item: made) {
                    Label("백업 파일 저장·보내기", systemImage: "square.and.arrow.up")
                }
            }
            Button("백업에서 되살리기…") { importing = true }
            if !autos.isEmpty {
                Menu("자동 백업으로 되돌리기 (\(autos.count)개)") {
                    ForEach(autos) { auto in
                        Button(auto.day) { askAuto(auto) }
                    }
                }
            }
        } header: {
            Text("백업")
        } footer: {
            Text("전체 백업은 카드·복습 기록과 문서 PDF(필기 포함)를 ZIP 파일 하나로 묶어요. 만든 다음 '파일'에 저장하거나 다른 기기로 보내요. 자동 백업은 하루에 한 번 카드와 기록만 남기고 최근 10개를 둬요. 되살리기 전의 라이브러리는 앱 안에 남겨요.")
        }
        .onAppear { autos = LibraryBackup.autoBackups(store) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result { inspect(url) }
        }
        .alert(pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { p in
            Button("되살리기", role: .destructive) { restore(p) }
            Button("취소", role: .cancel) {}
        } message: { p in
            Text(p.detail)
        }
        .alert("백업", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func makeBackup() {
        NotificationCenter.default.post(name: PadReaderModel.saveAll, object: nil)
        store.saveNow()
        let source = LibraryBackup.source(store)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Backup", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(LibraryBackup.suggestedName())
        working = true
        made = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try LibraryBackup.write(source, to: url, appVersion: version) }
            await MainActor.run {
                working = false
                switch result {
                case .success(let m):
                    made = url
                    if !m.missing.isEmpty {
                        message = "PDF를 이 기기에서 찾지 못한 문서 \(m.missing.count)개는 목록과 카드만 묶었어요: "
                            + m.missing.prefix(3).joined(separator: ", ")
                    }
                case .failure(let error):
                    message = "백업하지 못했어요. \(error.localizedDescription)"
                }
            }
        }
    }

    private func inspect(_ picked: URL) {
        // 파일 앱에서 고른 파일은 잠깐 열어 볼 권한만 있어서 앱 안으로 복사해 둔다
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString).zip")
        do {
            try FileManager.default.copyItem(at: picked, to: local)
            let m = try LibraryBackup.inspect(local)
            let date = m.created.formatted(date: .long, time: .shortened)
            pending = Pending(
                title: "이 백업으로 되살릴까요?",
                detail: "\(date)에 만든 백업이에요. 카드 \(m.cards)장, 복습 기록 \(m.reviews)건, 문서 \(m.documents.count)개. 지금 카드와 기록은 이 백업으로 바뀌어요. iCloud를 켜 두었으면 다른 기기의 카드가 다시 합쳐질 수 있어요.",
                run: { try LibraryBackup.restore(from: local, into: store) },
                done: { try? FileManager.default.removeItem(at: local) })
        } catch {
            try? FileManager.default.removeItem(at: local)
            message = error.localizedDescription
        }
    }

    private func askAuto(_ auto: LibraryBackup.AutoBackup) {
        pending = Pending(
            title: "\(auto.day) 상태로 되돌릴까요?",
            detail: "카드와 복습 기록이 그날 처음 연 때로 돌아가요. PDF와 필기는 그대로예요.",
            run: { try LibraryBackup.restoreAuto(auto, into: store) },
            done: {})
    }

    private func restore(_ p: Pending) {
        NotificationCenter.default.post(name: PadReaderModel.saveAll, object: nil)
        NotificationCenter.default.post(name: Self.libraryReplaced, object: nil)
        defer { p.done() }
        do {
            let r = try p.run()
            autos = LibraryBackup.autoBackups(store)
            message = "되살렸어요. 카드 \(r.cards)장, 복습 기록 \(r.reviews)건, 문서 \(r.documents)개" + (r.restoredFiles > 0 ? " (PDF \(r.restoredFiles)개)" : "") + "."
        } catch {
            message = "되살리지 못했어요. \(error.localizedDescription)"
        }
    }
}
