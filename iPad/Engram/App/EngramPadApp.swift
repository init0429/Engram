import EngramCore
import EngramLibrary
import EngramViews
import SwiftUI
import UIKit

/// Engram iPad·iPhone 앱. 맥 앱과 같은 코어(EngramCore)와 저장소(EngramLibrary)를 쓰고,
/// iCloud 로 문서·필기·카드·복습 기록을 맞춘다. iPhone 에서는 복습·틀린 문제·오늘 할 일만 한다.
@main
struct EngramPadApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var sync = CloudSync.shared
    @StateObject private var settings = StudySettings.shared
    @StateObject private var route = AppRoute.shared
    @StateObject private var focus = FocusFilter.shared
    @Environment(\.scenePhase) private var phase

    init() {
        CloudSync.shared.busyDocuments = { PadReaderModel.openDocuments }
        // 같이 쓰는 화면(문제 카드 등)이 쪽 그림을 그릴 때
        PageImages.region = { PadPageImages.region(docID: $0, page: $1, rect: $2) }
        CloudSync.shared.start()
    }

    @ViewBuilder
    private var root: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            PhoneRootView()
        } else {
            PadRootView()
        }
    }

    var body: some Scene {
        WindowGroup {
            root
                .environmentObject(store)
                .environmentObject(sync)
                .environmentObject(settings)
                .environmentObject(route)
                .environmentObject(focus)
                .onOpenURL { route.open($0) }
                .onAppear { TodayPublisher.shared.start(store: Store.shared, focus: FocusFilter.shared) }
                .task {
                    // 하루에 한 번 카드와 기록을 Backups/Auto 에 남긴다 (최근 10개)
                    LibraryBackup.autoBackup(Store.shared)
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
                TodayPublisher.shared.publish(store: Store.shared, focus: FocusFilter.shared)
            default:
                break
            }
        }
    }
}
