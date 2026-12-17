import Foundation

/// 새 버전 알림. 앱이 스스로 바꿔 깔지는 않고(자동 업데이트는 서명이 있어야 한다),
/// GitHub Releases 의 최신 버전을 보고 "새 버전이 있어요"라고 알려서 받으러 가게 한다.
/// 네트워크는 EngramLibrary 의 `ReleaseClient`, 화면은 맥 앱이 한다.
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    /// 0.10.2 → [0, 10, 2]
    public var parts: [Int]
    /// "1.0.0-rc.1" 의 "rc.1". 정식 버전이면 nil. 같은 번호면 사전 릴리스가 정식보다 앞이다 (Semantic Versioning).
    public var prerelease: String?

    /// "0.9.0", "v0.10.1", "1.0", "1.0.0-rc.1" 을 읽는다. "+build" 꼬리는 뗀다.
    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let cut = s.firstIndex(where: { $0 == "+" || $0 == " " }) { s = String(s[..<cut]) }
        var pre: String?
        if let dash = s.firstIndex(of: "-") {
            let tail = String(s[s.index(after: dash)...])
            pre = tail.isEmpty ? nil : tail
            s = String(s[..<dash])
        }
        let nums = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !nums.isEmpty, nums.count <= 4, nums.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        parts = nums.compactMap { $0 }
        prerelease = pre
    }

    public var description: String {
        parts.map(String.init).joined(separator: ".") + (prerelease.map { "-" + $0 } ?? "")
    }

    /// 모자란 자리는 0 으로 본다 (1.0 == 1.0.0). 번호가 같으면 1.0.0-rc.1 < 1.0.0-rc.2 < 1.0.0.
    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        switch (a.prerelease, b.prerelease) {
        case (nil, _): return false
        case (_?, nil): return true
        case let (p?, q?): return precedes(p, q)
        }
    }

    /// 사전 릴리스 꼬리 비교: 점으로 나눈 칸마다, 둘 다 숫자면 숫자로, 아니면 글자로 (숫자 칸이 앞)
    static func precedes(_ p: String, _ q: String) -> Bool {
        let a = p.split(separator: "."), b = q.split(separator: ".")
        for i in 0..<min(a.count, b.count) where a[i] != b[i] {
            switch (Int(a[i]), Int(b[i])) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a[i] < b[i]
            }
        }
        return a.count < b.count
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    public func hash(into hasher: inout Hasher) {
        var p = parts
        while p.last == 0 { p.removeLast() }
        hasher.combine(p)
        hasher.combine(prerelease)
    }

    /// 앱이 보여 주는 버전: Info.plist 의 EngramVersionLabel(사전 릴리스, 예: 1.0.0-rc.1)이 있으면 그것,
    /// 없으면 CFBundleShortVersionString (Apple 은 여기에 숫자와 점만 받는다).
    public static func label(info: [String: Any]?) -> String? {
        if let label = info?["EngramVersionLabel"] as? String, !label.isEmpty, !label.hasPrefix("$("),
           AppVersion(label) != nil {
            return label
        }
        return info?["CFBundleShortVersionString"] as? String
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
