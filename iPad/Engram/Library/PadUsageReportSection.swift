import EngramCore
import EngramLibrary
import EngramViews
import SwiftUI
import UIKit

/// 설정 › 사용자 테스트: 익명 통계를 내용을 본 다음 파일로 저장하거나 보낸다 (docs/USER-TEST.md)
struct PadUsageReportSection: View {
    @EnvironmentObject private var store: Store
    @State private var report: UsageReport?
    @State private var file: URL?

    var body: some View {
        Section {
            Button("사용 통계 내용 보고 내보내기…") { make() }
        } header: {
            Text("사용자 테스트")
        } footer: {
            Text("테스트에 참여했다면 카드 내용 없이 숫자로 된 사용 통계만 파일로 내보내 건네 주세요. 내보내기 전에 들어갈 내용을 모두 보여 드려요.")
        }
        .sheet(isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            if let report {
                NavigationStack {
                    UsageReportView(report: report) {
                        if let file {
                            ShareLink(item: file) {
                                Label("저장·보내기", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("닫기") { self.report = nil } }
                    }
                }
            }
        }
    }

    private func make() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let platform = UIDevice.current.userInterfaceIdiom == .phone ? "iphone" : "ipad"
        let r = UsageReport.make(store: store, appVersion: version, platform: platform)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("UsageReport", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(r.suggestedName)
        file = (try? r.encoded().write(to: url, options: .atomic)) != nil ? url : nil
        report = r
    }
}
