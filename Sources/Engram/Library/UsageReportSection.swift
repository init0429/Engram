import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 설정 › 데이터: 사용자 테스트에 참여한 사람이 익명 통계를 파일로 내보낸다 (docs/USER-TEST.md)
struct UsageReportSection: View {
    @ObservedObject private var store = Store.shared
    @State private var report: UsageReport?

    var body: some View {
        Section {
            HStack {
                Text("사용 통계")
                Spacer()
                Button("내용 보고 내보내기…") {
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
                    report = UsageReport.make(store: store, appVersion: version, platform: "mac")
                }
            }
        } header: {
            Text("사용자 테스트")
        } footer: {
            Text("테스트에 참여했다면 카드 내용 없이 숫자로 된 사용 통계만 파일로 내보내 건네 주세요. 내보내기 전에 들어갈 내용을 모두 보여 드려요.")
        }
        .sheet(item: Binding(get: { report.map(Identified.init) }, set: { report = $0?.report })) { item in
            UsageReportView(report: item.report) {
                Button("취소") { report = nil }
                    .keyboardShortcut(.cancelAction)
                Button("파일로 저장…") { save(item.report) }
                    .keyboardShortcut(.defaultAction)
            }
            .frame(width: 560, height: 560)
        }
    }

    private struct Identified: Identifiable {
        let id = UUID()
        let report: UsageReport
    }

    private func save(_ r: UsageReport) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = r.suggestedName
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try r.encoded().write(to: url, options: .atomic)
            report = nil
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
