import AppIntents
import EngramCore
import EngramLibrary
import Foundation

/// "10분 복습 시작": 앱을 열고 정한 시간에 풀 만큼만 복습한다 (Siri·단축어·Spotlight·동작 버튼)
struct StartReviewIntent: AppIntent {
    static let title: LocalizedStringResource = "10분 복습 시작"
    static let description: IntentDescription? = IntentDescription("Engram을 열고 정한 시간 동안 풀 만큼만 복습해요.")
    static let openAppWhenRun = true

    @Parameter(title: "시간(분)", default: 10, inclusiveRange: (1, 60))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$minutes)분 복습 시작")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.shared.pending = .review(minutes: minutes)
        return .result()
    }
}

/// 틀린 문제 다시 풀기
struct ReviewMistakesIntent: AppIntent {
    static let title: LocalizedStringResource = "틀린 문제 다시 풀기"
    static let description: IntentDescription? = IntentDescription("두 번 이상 틀린 문제를 섞어서 다시 풀어요. 복습 일정은 바꾸지 않아요.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.shared.pending = .mistakes
        return .result()
    }
}

struct EngramShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartReviewIntent(),
                    phrases: ["\(.applicationName)에서 10분 복습", "\(.applicationName) 복습 시작"],
                    shortTitle: "10분 복습",
                    systemImageName: "timer")
        AppShortcut(intent: ReviewMistakesIntent(),
                    phrases: ["\(.applicationName)에서 틀린 문제 풀기"],
                    shortTitle: "틀린 문제",
                    systemImageName: "exclamationmark.arrow.triangle.2.circlepath")
    }
}

// MARK: - 집중 모드 필터

/// 집중 모드 필터에서 고르는 폴더
struct FolderEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "폴더"
    static let defaultQuery = FolderQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct FolderQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [FolderEntity] {
        Store.shared.folders.filter { identifiers.contains($0.id) }.map { FolderEntity(id: $0.id, name: $0.name) }
    }

    @MainActor
    func suggestedEntities() async throws -> [FolderEntity] {
        Store.shared.folders.map { FolderEntity(id: $0.id, name: $0.name) }
    }
}

/// 설정 앱 › 집중 모드 › 집중 모드 필터 › Engram: 이 집중 모드 동안 복습할 폴더
struct EngramFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "복습할 폴더"
    static let description: IntentDescription? = IntentDescription("집중 모드가 켜져 있는 동안 고른 폴더의 카드만 복습하고, 위젯도 그 폴더만 세요.")

    @Parameter(title: "폴더")
    var folders: [FolderEntity]?

    var displayRepresentation: DisplayRepresentation {
        let names: [String] = (folders ?? []).map(\.name)
        let text: String = names.isEmpty ? "모든 폴더" : names.joined(separator: ", ")
        return DisplayRepresentation(title: "\(text)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        FocusFilter.shared.folderIDs = Set((folders ?? []).map(\.id))
        return .result()
    }
}
