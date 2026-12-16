import Foundation

/// 새 버전 알림. 앱이 스스로 바꿔 깔지는 않고(자동 업데이트는 서명이 있어야 한다),
/// GitHub Releases 의 최신 버전을 보고 "새 버전이 있어요"라고 알려서 받으러 가게 한다.
/// 네트워크는 EngramLibrary 의 `ReleaseClient`, 화면은 맥 앱이 한다.
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    /// 0.10.2 → [0, 10, 2]
    public var parts: [Int]

    /// "0.9.0", "v0.10.1", "1.0" 을 읽는다. "-beta", "+build" 같은 꼬리는 뗀다.
    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" || $0 == " " }) { s = String(s[..<cut]) }
        let nums = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !nums.isEmpty, nums.count <= 4, nums.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        parts = nums.compactMap { $0 }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    /// 모자란 자리는 0 으로 본다 (1.0 == 1.0.0)
    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    public func hash(into hasher: inout Hasher) {
        var p = parts
        while p.last == 0 { p.removeLast() }
        hasher.combine(p)
    }
}

/// GitHub Releases API 의 릴리스 하나 (필요한 것만)
public struct ReleaseInfo: Decodable, Equatable, Sendable {
    public struct Asset: Decodable, Equatable, Sendable {
        public var name: String
        public var downloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name, downloadURL = "browser_download_url"
        }

        public init(name: String, downloadURL: URL) {
            self.name = name
            self.downloadURL = downloadURL
        }
    }

    public var tag: String
    public var name: String?
    /// 릴리스 페이지 (노트와 내려받을 파일이 있다)
    public var pageURL: URL
    public var draft: Bool
    public var prerelease: Bool
    public var assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tag = "tag_name", name, pageURL = "html_url", draft, prerelease, assets
    }

    public init(tag: String, name: String? = nil, pageURL: URL, draft: Bool = false, prerelease: Bool = false,
                assets: [Asset] = []) {
        self.tag = tag
        self.name = name
        self.pageURL = pageURL
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }

    public var version: AppVersion? { AppVersion(tag) }

    /// 맥 앱 압축 파일
    public var macDownload: URL? {
        assets.first { $0.name.hasSuffix(".zip") && $0.name.contains("-mac") }?.downloadURL
    }
}

public enum UpdatePolicy {
    /// 저절로 확인하는 간격
    public static let interval: TimeInterval = 24 * 60 * 60

    public static func shouldCheck(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // 시계를 뒤로 돌렸으면 다시 확인한다
        return now.timeIntervalSince(lastCheck) >= interval || now < lastCheck
    }

    /// 이 릴리스를 알려 줄지. 건너뛰기로 한 버전은 저절로 확인할 때만 숨긴다 (직접 확인하면 보여 준다).
    public static func offers(_ release: ReleaseInfo, current: AppVersion, skipped: String?, manual: Bool) -> Bool {
        guard !release.draft, !release.prerelease, let latest = release.version, current < latest else { return false }
        if !manual, let skipped, let s = AppVersion(skipped), s == latest { return false }
        return true
    }
}
