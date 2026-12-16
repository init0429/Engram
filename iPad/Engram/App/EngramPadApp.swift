import EngramCore
import EngramLibrary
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
        CloudSync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            PadRootView()
                .environmentObject(store)
                .environmentObject(sync)
                .environmentObject(settings)
        }
        .onChange(of: phase) { _, new in
            switch new {
            case .active:
                CloudSync.shared.syncSoon(after: 1)
            case .background:
                NotificationCenter.default.post(name: PadReaderModel.saveAll, object: nil)
                Store.shared.saveNow()
            default:
                break
            }
        }
    }
}
