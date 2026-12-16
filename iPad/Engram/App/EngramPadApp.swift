import EngramCore
import EngramLibrary
import EngramViews
import SwiftUI

/// Engram iPad 앱. 맥 앱과 같은 코어(EngramCore)와 저장소(EngramLibrary)를 쓰고,
/// iCloud 로 문서·필기·카드·복습 기록을 맞춘다.
@main
struct EngramPadApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var sync = CloudSync.shared
    @StateObject private var settings = StudySettings.shared
    @Environment(\.scenePhase) private var phase

    init() {
        CloudSync.shared.busyDocuments = { PadReaderModel.openDocuments }
        // 같이 쓰는 화면(문제 카드 등)이 쪽 그림을 그릴 때
        PageImages.region = { PadPageImages.region(docID: $0, page: $1, rect: $2) }
        CloudSync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            PadRootView()
                .environmentObject(store)
                .environmentObject(sync)
                .environmentObject(settings)
                .task {
                    // 내 기록으로 FSRS 다시 맞추기: 한 달에 한 번이나 기록이 두 배가 됐을 때만 (뒤에서 계산)
                    try? await Task.sleep(for: .seconds(8))
                    await FSRSTuning.shared.refit()
                }
        }
        .onChange(of: phase) { _, new in
            switch new {
            case .active:
                CloudSync.shared.syncSoon(after: 1)
                Store.shared.updateComeback()
            case .background:
                NotificationCenter.default.post(name: PadReaderModel.saveAll, object: nil)
                Store.shared.saveNow()
            default:
                break
            }
        }
    }
}
