import Combine
import EngramCore
import EngramLibrary
import Foundation
import WidgetKit

/// 위젯·바로가기·Siri 에서 온 요청 (engram://… 주소나 App Intent). 화면이 받아서 처리하고 비운다.
final class AppRoute: ObservableObject {
    static let shared = AppRoute()

    @Published var pending: EngramLink?

    func open(_ url: URL) {
        if let link = EngramLink(url: url) { pending = link }
    }
}

/// 집중 모드 필터: 집중 모드가 켜져 있는 동안 고른 폴더의 카드만 복습한다.
/// 이 기기에만 둔다 (iCloud 로 맥에 넘기지 않는다).
final class FocusFilter: ObservableObject {
    static let shared = FocusFilter()
    private static let key = "focus.folders"

    @Published var folderIDs: Set<UUID> {
        didSet { UserDefaults.standard.set(folderIDs.map(\.uuidString), forKey: Self.key) }
    }

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        folderIDs = Set(raw.compactMap(UUID.init(uuidString:)))
    }

    /// 지금 복습할 문서들 (필터가 없거나 고른 폴더가 다 지워졌으면 nil = 모두)
    func scope(in store: Store) -> Set<UUID>? {
        let live = folderIDs.filter { store.folder($0) != nil }
        return live.isEmpty ? nil : store.docIDs(inFolders: live)
    }

    /// 화면에 보일 이름 ("수학, 영어")
    func label(in store: Store) -> String? {
        let names = store.folders.filter { folderIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

/// 라이브러리가 바뀌면 위젯이 볼 '오늘 할 일' 파일을 고쳐 쓰고 위젯을 다시 그리게 한다.
/// App Group(ENGRAM_APP_GROUP)을 아직 정하지 않았으면 아무것도 하지 않는다.
final class TodayPublisher {
    static let shared = TodayPublisher()
    private var bag: Set<AnyCancellable> = []

    func start(store: Store, focus: FocusFilter) {
        guard bag.isEmpty, TodaySnapshot.sharedURL(group: TodaySnapshot.appGroup) != nil else { return }
        store.objectWillChange.map { _ in () }
            .merge(with: focus.$folderIDs.map { _ in () })
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] in self?.publish(store: store, focus: focus) }
            .store(in: &bag)
        publish(store: store, focus: focus)
    }

    func publish(store: Store, focus: FocusFilter) {
        let snapshot = store.todaySnapshot(scope: focus.scope(in: store))
        if snapshot.save() { WidgetCenter.shared.reloadAllTimelines() }
    }
}
