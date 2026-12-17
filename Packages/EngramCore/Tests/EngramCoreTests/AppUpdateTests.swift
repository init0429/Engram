import Foundation
import Testing
@testable import EngramCore

@Suite("새 버전 알림")
struct AppUpdateTests {
    func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> ReleaseInfo {
        ReleaseInfo(tag: tag, pageURL: URL(string: "https://github.com/o/r/releases/tag/\(tag)")!,
                    draft: draft, prerelease: prerelease)
    }

    @Test("버전 번호를 읽는다")
    func parse() {
        #expect(AppVersion("0.9.0")?.parts == [0, 9, 0])
        #expect(AppVersion("v0.10.1")?.parts == [0, 10, 1])
        #expect(AppVersion(" 1.0 ")?.parts == [1, 0])
        #expect(AppVersion("v1.2.3-beta.1")?.parts == [1, 2, 3])
        #expect(AppVersion("1.0+5")?.parts == [1, 0])
        #expect(AppVersion("2")?.parts == [2])
        #expect(AppVersion("v0.10.1")?.description == "0.10.1")
        for bad in ["", "v", "abc", "1..2", "1.-2", "1.2.x", "1.2.3.4.5"] {
            #expect(AppVersion(bad) == nil, "\(bad)")
        }
    }

    @Test("자리마다 숫자로 비교한다 (0.10 은 0.9 보다 새 버전)")
    func compare() throws {
        func v(_ s: String) throws -> AppVersion { try #require(AppVersion(s)) }
        #expect(try v("0.9.0") < v("0.10.0"))
        #expect(try v("0.10.0") < v("1.0"))
        #expect(try v("0.9.0") < v("0.9.1"))
        #expect(try !(v("1.0") < v("1.0.0")))
        #expect(try v("1.0") == v("1.0.0"))
        #expect(try Set([v("1.0"), v("1.0.0"), v("v1")]).count == 1)
        #expect(try [v("1.0"), v("0.9.2"), v("0.10")].max() == v("1.0.0"))
    }

    @Test("사전 릴리스는 같은 번호의 정식 버전보다 앞이다")
    func prerelease() throws {
        func v(_ s: String) throws -> AppVersion { try #require(AppVersion(s)) }
        #expect(try v("v1.0.0-rc.1").prerelease == "rc.1")
        #expect(try v("v1.0.0-rc.1").description == "1.0.0-rc.1")
        #expect(try v("0.12.0") < v("1.0.0-rc.1"))
        #expect(try v("1.0.0-rc.1") < v("1.0.0-rc.2"))
        #expect(try v("1.0.0-rc.2") < v("1.0.0-rc.10"))
        #expect(try v("1.0.0-beta") < v("1.0.0-rc.1"))
        #expect(try v("1.0.0-rc.1") < v("1.0.0"))
        #expect(try v("1.0.0") < v("1.0.1-rc.1"))
        #expect(try v("1.0.0-rc.1") != v("1.0.0"))
        #expect(try Set([v("1.0.0-rc.1"), v("1.0-rc.1"), v("1.0.0")]).count == 2)
        // rc 를 쓰는 사람에게 정식 1.0.0 을 알린다. 0.x 정식 사용자에게 rc 는 알리지 않는다 (사전 릴리스라서).
        #expect(UpdatePolicy.offers(release("v1.0.0"), current: try v("1.0.0-rc.1"), skipped: nil, manual: false))
        #expect(!UpdatePolicy.offers(release("v1.0.0-rc.1", prerelease: true), current: try v("0.12.0"),
                                     skipped: nil, manual: true))
        #expect(!UpdatePolicy.offers(release("v0.12.0"), current: try v("1.0.0-rc.1"), skipped: nil, manual: true))
    }

    @Test("Info.plist 에 사전 릴리스 이름이 있으면 그것을 버전으로 쓴다")
    func label() {
        #expect(AppVersion.label(info: ["CFBundleShortVersionString": "1.0.0", "EngramVersionLabel": "1.0.0-rc.1"])
                == "1.0.0-rc.1")
        #expect(AppVersion.label(info: ["CFBundleShortVersionString": "1.0.0", "EngramVersionLabel": ""]) == "1.0.0")
        #expect(AppVersion.label(info: ["CFBundleShortVersionString": "1.0.0",
                                        "EngramVersionLabel": "$(ENGRAM_VERSION_LABEL)"]) == "1.0.0")
        #expect(AppVersion.label(info: ["CFBundleShortVersionString": "0.12.0"]) == "0.12.0")
        #expect(AppVersion.label(info: nil) == nil)
    }

    @Test("GitHub 응답에서 태그, 페이지, 맥 압축 파일을 꺼낸다")
    func decode() throws {
        let json = """
        {
          "url": "https://api.github.com/repos/o/r/releases/1",
          "html_url": "https://github.com/o/r/releases/tag/v0.10.0",
          "id": 1,
          "tag_name": "v0.10.0",
          "name": "Engram 0.10.0",
          "draft": false,
          "prerelease": false,
          "published_at": "2027-01-10T00:00:00Z",
          "assets": [
            { "name": "SHA256SUMS.txt", "size": 100,
              "browser_download_url": "https://github.com/o/r/releases/download/v0.10.0/SHA256SUMS.txt" },
            { "name": "Engram-0.10.0-mac-arm64.zip", "size": 9000000,
              "browser_download_url": "https://github.com/o/r/releases/download/v0.10.0/Engram-0.10.0-mac-arm64.zip" }
          ],
          "body": "노트"
        }
        """
        let r = try JSONDecoder().decode(ReleaseInfo.self, from: Data(json.utf8))
        #expect(r.tag == "v0.10.0")
        #expect(r.name == "Engram 0.10.0")
        #expect(r.version == AppVersion("0.10.0"))
        #expect(r.pageURL.absoluteString == "https://github.com/o/r/releases/tag/v0.10.0")
        #expect(r.assets.count == 2)
        #expect(r.macDownload?.lastPathComponent == "Engram-0.10.0-mac-arm64.zip")
        #expect(release("v1.0").macDownload == nil)
    }

    @Test("하루에 한 번만 저절로 확인한다")
    func interval() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(UpdatePolicy.shouldCheck(lastCheck: nil, now: now))
        #expect(!UpdatePolicy.shouldCheck(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdatePolicy.shouldCheck(lastCheck: now.addingTimeInterval(-UpdatePolicy.interval), now: now))
        // 시계를 뒤로 돌렸으면 기다리지 않는다
        #expect(UpdatePolicy.shouldCheck(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    @Test("새 정식 버전만 알리고, 건너뛴 버전은 직접 확인할 때만 보여 준다")
    func offers() throws {
        let current = try #require(AppVersion("0.9.0"))
        #expect(UpdatePolicy.offers(release("v0.10.0"), current: current, skipped: nil, manual: false))
        #expect(!UpdatePolicy.offers(release("v0.9.0"), current: current, skipped: nil, manual: true))
        #expect(!UpdatePolicy.offers(release("v0.8.0"), current: current, skipped: nil, manual: true))
        #expect(!UpdatePolicy.offers(release("v1.0", draft: true), current: current, skipped: nil, manual: true))
        #expect(!UpdatePolicy.offers(release("v1.0-rc1", prerelease: true), current: current, skipped: nil, manual: true))
        #expect(!UpdatePolicy.offers(release("nightly"), current: current, skipped: nil, manual: true))

        #expect(!UpdatePolicy.offers(release("v0.10.0"), current: current, skipped: "0.10.0", manual: false))
        #expect(UpdatePolicy.offers(release("v0.10.0"), current: current, skipped: "0.10.0", manual: true))
        // 건너뛴 뒤에 더 새 버전이 나오면 다시 알린다
        #expect(UpdatePolicy.offers(release("v0.11.0"), current: current, skipped: "0.10.0", manual: false))
    }
}
