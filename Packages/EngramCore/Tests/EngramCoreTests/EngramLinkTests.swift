import Foundation
import Testing
@testable import EngramCore

@Suite("앱 여는 주소 (위젯·바로가기)")
struct EngramLinkTests {
    @Test("만든 주소를 다시 읽는다")
    func roundTrip() {
        for link in [EngramLink.review(minutes: 10), .review(minutes: nil), .mistakes, .today] {
            #expect(EngramLink(url: link.url) == link)
        }
    }

    @Test("이상한 값은 고치거나 버린다")
    func tolerant() {
        #expect(EngramLink(url: URL(string: "engram://review?minutes=0")!) == .review(minutes: 1))
        #expect(EngramLink(url: URL(string: "engram://review?minutes=999")!) == .review(minutes: 120))
        #expect(EngramLink(url: URL(string: "engram://review?minutes=abc")!) == .review(minutes: nil))
        #expect(EngramLink(url: URL(string: "ENGRAM://Mistakes")!) == .mistakes)
        #expect(EngramLink(url: URL(string: "engram://")!) == .today)
        #expect(EngramLink(url: URL(string: "engram://settings")!) == nil)
        #expect(EngramLink(url: URL(string: "https://review")!) == nil)
    }
}
