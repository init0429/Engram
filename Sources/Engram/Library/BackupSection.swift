import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 설정 › 데이터: 전체 백업과 복원, 자동 백업으로 되돌리기
struct BackupSection: View {
    // 설정 창에는 저장소를 넘기지 않아서 앱의 저장소를 바로 본다
    @ObservedObject private var store = Store.shared
    @State private var autos: [LibraryBackup.AutoBackup] = []
    @State private var working = false
    @State private var message: String?
    @State private var pending: PendingRestore?

    struct PendingRestore: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let run: () throws -> LibraryBackup.RestoreReport
    }

    var body: some View {
        Section {
            HStack {
                Text("전체 백업")
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("백업 만들기…", action: makeBackup).disabled(working)
                Button("백업에서 복원…", action: pickBackup).disabled(working)
            }
            if !autos.isEmpty {
                HStack {
                    Text("자동 백업 \(autos.count)개")
                    Spacer()
                    Menu("이날로 되돌리기") {
                        ForEach(autos) { auto in
                            Button("\(auto.day) (\(ByteCountFormatter.string(fromByteCount: Int64(auto.size), countStyle: .file)))") {
                                askAuto(auto)
                            }
                        }
                    }
                    .fixedSize()
                }
            }
        } header: {
            Text("백업")
        } footer: {
            Text("전체 백업은 카드·복습 기록과 문서 PDF(필기 포함)를 ZIP 파일 하나로 묶어요. 다른 맥이나 iPad에서도 되살릴 수 있어요. 자동 백업은 하루에 한 번 카드와 기록만 데이터 폴더의 Backups/Auto에 남기고 최근 10개를 둬요. 되살리기 전의 라이브러리는 Backups에 남겨요.")
        }
        .onAppear { autos = LibraryBackup.autoBackups(store) }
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

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private func makeBackup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LibraryBackup.suggestedName()
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        AppState.shared.saveAll()
        store.saveNow()
        let source = LibraryBackup.source(store)
        let version = appVersion
        working = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try LibraryBackup.write(source, to: url, appVersion: version) }
            await MainActor.run {
                working = false
                switch result {
                case .success(let m):
                    var text = "카드 \(m.cards)장, 복습 기록 \(m.reviews)건, 문서 \(m.documents.count - m.missing.count)개를 묶었어요."
                    if !m.missing.isEmpty {
                        text += "\nPDF를 찾지 못한 문서: " + m.missing.prefix(5).joined(separator: ", ")
                            + (m.missing.count > 5 ? " 외 \(m.missing.count - 5)개" : "")
                    }
                    message = text
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failure(let error):
                    message = "백업하지 못했어요. \(error.localizedDescription)"
                }
            }
        }
    }

    private func pickBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let m = try LibraryBackup.inspect(url)
            let date = m.created.formatted(date: .long, time: .shortened)
            pending = PendingRestore(
                title: "이 백업으로 되살릴까요?",
                detail: "\(date)에 만든 백업이에요 (Engram \(m.appVersion)). 카드 \(m.cards)장, 복습 기록 \(m.reviews)건, 문서 \(m.documents.count)개. 지금 카드와 기록은 이 백업으로 바뀌고, 지금 라이브러리는 데이터 폴더의 Backups에 남아요. iCloud를 켜 두었으면 다른 기기의 카드가 다시 합쳐질 수 있어요.",
                run: { try LibraryBackup.restore(from: url, into: store) })
        } catch {
            message = error.localizedDescription
        }
    }

    private func askAuto(_ auto: LibraryBackup.AutoBackup) {
        pending = PendingRestore(
            title: "\(auto.day) 상태로 되돌릴까요?",
            detail: "카드와 복습 기록이 그날 처음 연 때로 돌아가요. PDF와 필기는 그대로예요. 지금 라이브러리는 데이터 폴더의 Backups에 남아요.",
            run: { try LibraryBackup.restoreAuto(auto, into: store) })
    }

    private func restore(_ p: PendingRestore) {
        AppState.shared.closeAllReaders()
        do {
            let r = try p.run()
            autos = LibraryBackup.autoBackups(store)
            message = "되살렸어요. 카드 \(r.cards)장, 복습 기록 \(r.reviews)건, 문서 \(r.documents)개" + (r.restoredFiles > 0 ? " (PDF \(r.restoredFiles)개)" : "") + "."
        } catch {
            message = "되살리지 못했어요. \(error.localizedDescription)"
        }
    }
}
