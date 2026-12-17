import AppKit
import SwiftUI

/// 새 버전 알림: 하루에 한 번 GitHub Releases 를 보고, 새 버전이 있으면 받으러 가게 한다.
/// 앱을 스스로 바꿔 깔지는 않는다 (그러려면 Developer ID 서명이 있어야 한다).
@MainActor
final class UpdateCenter: ObservableObject {
    static let shared = UpdateCenter()

    /// 알려 줄 새 버전 (닫거나 건너뛰면 nil)
    @Published private(set) var available: ReleaseInfo?
    @Published private(set) var checking = false
    @Published private(set) var lastCheck: Date?
    /// 하루에 한 번 저절로 확인
    @Published var autoCheck: Bool { didSet { defaults.set(autoCheck, forKey: Keys.auto) } }

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let auto = "update.autoCheck"
        static let last = "update.lastCheck"
        static let skipped = "update.skipped"
    }

    private init() {
        autoCheck = defaults.object(forKey: Keys.auto) as? Bool ?? true
        lastCheck = defaults.object(forKey: Keys.last) as? Date
    }

    var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// 이 빌드가 새 버전을 확인할 수 있는지 (.app 으로 실행했고 저장소가 정해져 있을 때)
    var isConfigured: Bool {
        ReleaseClient.configuredRepository != nil && currentVersion.flatMap(AppVersion.init) != nil
    }

    /// 앱을 켤 때: 마지막 확인에서 하루가 지났으면 조용히 확인한다
    func checkOnLaunch() {
        guard autoCheck, isConfigured, UpdatePolicy.shouldCheck(lastCheck: lastCheck, now: Date()) else { return }
        Task { await check(manual: false) }
    }

    /// 메뉴나 설정에서 직접 확인: 결과를 늘 알려 준다
    func checkNow() {
        Task { await check(manual: true) }
    }

    private func check(manual: Bool) async {
        guard !checking else { return }
        guard let repo = ReleaseClient.configuredRepository, let version = currentVersion,
              let current = AppVersion(version) else {
            if manual { inform("새 버전을 확인할 수 없는 빌드예요", "Engram.app으로 실행해야 확인할 수 있어요.") }
            return
        }
        checking = true
        defer { checking = false }
        do {
            let release = try await ReleaseClient(repository: repo, appVersion: version).latest()
            lastCheck = Date()
            defaults.set(lastCheck, forKey: Keys.last)
            let skipped = defaults.string(forKey: Keys.skipped)
            if let release, UpdatePolicy.offers(release, current: current, skipped: skipped, manual: manual) {
                if manual {
                    available = nil
                    offer(release, current: version)
                } else {
                    available = release
                }
            } else {
                available = nil
                if manual { inform("최신 버전이에요", "지금 쓰는 버전(\(version))이 가장 새 버전이에요.") }
            }
        } catch {
            // 저절로 확인할 때는 조용히 넘어가고 다음에 다시 본다
            guard manual else { return }
            let reason: String
            switch error {
            case ReleaseClient.Failure.status(let code): reason = "GitHub가 요청을 받지 않았어요 (\(code)). 잠시 뒤에 다시 해 보세요."
            case ReleaseClient.Failure.network: reason = "인터넷 연결을 확인해 주세요."
            default: reason = "응답을 읽지 못했어요."
            }
            inform("새 버전을 확인하지 못했어요", reason)
        }
    }

    /// 릴리스 페이지를 연다 (노트와 내려받을 파일이 있다)
    func download(_ release: ReleaseInfo) {
        NSWorkspace.shared.open(release.pageURL)
        available = nil
    }

    /// 이 버전은 다시 알리지 않는다 (직접 확인하면 보여 준다)
    func skip(_ release: ReleaseInfo) {
        defaults.set(release.version?.description ?? release.tag, forKey: Keys.skipped)
        available = nil
    }

    /// 나중에: 이번에는 닫고 하루 뒤 다시 알린다
    func later() {
        available = nil
    }

    // MARK: 알림 창

    private func offer(_ release: ReleaseInfo, current: String) {
        let alert = NSAlert()
        alert.messageText = "새 버전(\(release.version?.description ?? release.tag))이 나왔어요"
        alert.informativeText = "지금 쓰는 버전은 \(current)이에요. 릴리스 페이지에서 무엇이 바뀌었는지 보고 받을 수 있어요. 새 앱으로 바꿔도 카드와 복습 기록은 그대로 남아요."
        alert.addButton(withTitle: "받으러 가기")
        alert.addButton(withTitle: "나중에")
        alert.addButton(withTitle: "이 버전 건너뛰기")
        switch alert.runModal() {
        case .alertFirstButtonReturn: download(release)
        case .alertThirdButtonReturn: skip(release)
        default: later()
        }
    }

    private func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

/// 메인 창 오른쪽 아래에 뜨는 새 버전 알림
struct UpdateBanner: View {
    let release: ReleaseInfo
    @ObservedObject var updates: UpdateCenter

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("새 버전(\(release.version?.description ?? release.tag))이 나왔어요")
                    .font(.headline)
                Text("지금 \(updates.currentVersion ?? "") · 바꿔도 카드와 기록은 그대로예요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("받으러 가기") { updates.download(release) }
                .buttonStyle(.borderedProminent)
            Menu {
                Button("나중에") { updates.later() }
                Button("이 버전 건너뛰기") { updates.skip(release) }
            } label: {
                Image(systemName: "xmark")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("닫기")
            .accessibilityLabel("새 버전 알림 닫기")
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("새 버전 알림")
    }
}
