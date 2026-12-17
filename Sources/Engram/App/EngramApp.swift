import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // 같이 쓰는 화면(문제 카드 등)이 쪽 그림을 그릴 때 맥 캐시를 쓴다
        PageImages.region = { PageImageCache.shared.region(docID: $0, page: $1, rect: $2) }
        // 공부 계획 알림을 설정과 맞춰 두고, 계획을 바꾸면 다시 건다
        StudySettings.onPlanChange = { Reminder.reschedule() }
        Reminder.reschedule()
        // iCloud: 열려 있는 문서의 PDF 는 바꾸지 않는다 (닫은 뒤에 맞춘다)
        CloudSync.shared.busyDocuments = { AppState.shared.openDocumentIDs }
        NotificationCenter.default.addObserver(forName: CloudSync.pdfReplaced, object: nil, queue: .main) { note in
            AppState.shared.dropStaleReaders(note.userInfo?["ids"] as? [UUID] ?? [])
        }
        CloudSync.shared.start()
        // 며칠 쉬고 돌아왔으면 밀린 복습을 며칠에 나눈다
        Store.shared.updateComeback()
        // 하루에 한 번 카드와 기록을 Backups/Auto 에 남긴다 (최근 10개)
        LibraryBackup.autoBackup(Store.shared)
        // 새 버전 알림: 켜자마자 부르지 않고 조금 뒤에, 하루에 한 번만 확인한다
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            UpdateCenter.shared.checkOnLaunch()
            // 내 기록으로 FSRS 다시 맞추기: 한 달에 한 번이나 기록이 두 배가 됐을 때만 (뒤에서 계산)
            await FSRSTuning.shared.refit()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        CloudSync.shared.syncSoon(after: 1)
        Store.shared.updateComeback()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        AppState.shared.open(urls: urls)
    }

    func applicationWillResignActive(_ notification: Notification) {
        AppState.shared.saveAll()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.saveAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct EngramApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState.shared
    @StateObject private var store = Store.shared

    var body: some Scene {
        Window("Engram", id: "main") {
            ContentView()
                .environmentObject(app)
                .environmentObject(store)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("업데이트 확인…") { UpdateCenter.shared.checkNow() }
            }
            CommandGroup(replacing: .newItem) {
                Button("파일 열기…") { AppState.shared.presentOpenPanel() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .help) {
                Button("튜토리얼 다시 하기") { AppState.shared.startTutorial() }
            }
            CommandMenu("공부") {
                Button("복습 시작") { AppState.shared.startReview() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("10분만 복습") { AppState.shared.startReview(minutes: 10) }
                Button("홈") { AppState.shared.selection = .home }
                    .keyboardShortcut("0", modifiers: .command)
                Button("카드 보관함") { AppState.shared.selection = .cards }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("전체 검색") { AppState.shared.selection = .search }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("새 폴더…") { AppState.shared.newFolder() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("명령 팔레트…") { AppState.shared.showPalette = true }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                Button("Anki 덱 가져오기 (.apkg)…") { AppState.shared.presentAnkiImport() }
                Button("모든 카드 내보내기 (Anki 덱)…") { AppState.shared.exportAnkiPackage() }
                Button("모든 카드 내보내기 (Anki CSV)…") { AppState.shared.exportCards() }
                Divider()
                Text("도구: V 선택, H 형광펜, P 펜, E 지우개, O 가리개, Q 질문")
                Text("형광펜 색: 1 핵심, 2 정의, 3 예시, 4 모르겠음")
                Text("펜: 1~6 색, [ ] 굵기, M 마커")
                Text("R 가리기 모드, Esc 선택 도구")
                Text("복습: Space 정답, 1~4 평가, ⌘Z 평가 되돌리기")
            }
            ReaderCommands(app: app)
        }

        Settings {
            SettingsView()
        }
    }
}

/// 메뉴 막대의 '문서' 메뉴: 리더 툴바에서 '더 보기'로 옮긴 것들을 단축키와 함께 둔다
struct ReaderCommands: Commands {
    @ObservedObject var app: AppState
    @AppStorage("showThumbnails") private var showThumbs = true
    @AppStorage("showInspector") private var showInspector = true

    var body: some Commands {
        CommandMenu("문서") {
            // 리더는 누르는 순간에 찾는다 (문서를 막 열었을 때는 아직 만들어지는 중일 수 있다)
            let documentOpen: Bool = {
                if case .document = app.selection { return true }
                return false
            }()
            Button("이 페이지 책갈피") { app.activeReader?.toggleBookmark() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!documentOpen)
            Menu("집중 타이머") {
                ForEach([15, 25, 50], id: \.self) { m in
                    Button("\(m)분 집중") { app.activeReader?.startFocus(minutes: m) }
                }
            }
            .disabled(!documentOpen)
            Button("카드 후보 보기…") { app.activeReader?.openSuggestions() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(!documentOpen)
            Divider()
            Toggle("페이지 미리보기", isOn: $showThumbs)
            Toggle("정리 패널", isOn: $showInspector)
        }
    }
}
