import Foundation
import Testing
@testable import EngramCore

@Suite("복습 기록 보존 (저장 형식 3)")
struct ReviewHistoryTests {
    let doc = UUID()

    func encode<T: Encodable>(_ value: T) throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return String(decoding: try enc.encode(value), as: UTF8.self)
    }

    func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(type, from: Data(json.utf8))
    }

    @Test("예전 기록은 몰아보기 표시로 종류를 짐작한다")
    func effectiveKind() {
        let card = UUID()
        let old = ReviewEvent(cardID: card, docID: doc, date: t0, rating: 3, seconds: 2)
        let oldCram = ReviewEvent(cardID: card, docID: doc, date: t0, rating: 3, seconds: 2, cram: true)
        #expect(old.effectiveKind == .review)
        #expect(oldCram.effectiveKind == .cram)

        let pre = ReviewEvent(cardID: card, docID: doc, date: t0, rating: 1, seconds: 2, kind: .pretest)
        #expect(pre.effectiveKind == .pretest)
        #expect(pre.cram == true, "일정을 바꾸지 않는 기록은 예전 앱에서도 몰아보기로 보인다")
        let cover = ReviewEvent(cardID: card, docID: doc, date: t0, rating: 3, seconds: 2, kind: .cover)
        #expect(cover.cram == nil)
        #expect(ReviewKind.allCases.filter(\.affectsSchedule) == [.review, .cover])
    }

    @Test("기록 하나는 숫자 배열로, 기본값은 뒤에서부터 생략한다")
    func packedShape() throws {
        let card = UUID()
        let date = Date(timeIntervalSince1970: 1_772_442_000.1234)
        let plain = ReviewHistory.Packed(ReviewEvent(cardID: card, docID: doc, date: date, rating: 3, seconds: 0))
        #expect(try encode(plain) == "[1772442000123,3]")
        let timed = ReviewHistory.Packed(ReviewEvent(cardID: card, docID: doc, date: date, rating: 4, seconds: 2.46))
        #expect(try encode(timed) == "[1772442000123,4,25]")
        let cram = ReviewHistory.Packed(ReviewEvent(cardID: card, docID: doc, date: date, rating: 1, seconds: 3,
                                                    kind: .cram))
        #expect(try encode(cram) == "[1772442000123,1,30,1]")
        let sure = ReviewHistory.Packed(ReviewEvent(cardID: card, docID: doc, date: date, rating: 1, seconds: 3,
                                                    kind: .review, confidence: .sure))
        #expect(try encode(sure) == "[1772442000123,1,30,0,1]")

        // 짧게 적힌 것도, null 이 들어간 것도 읽는다
        #expect(try decode(ReviewHistory.Packed.self, "[1772442000123,3]") == plain)
        let withNull = try decode(ReviewHistory.Packed.self, "[1772442000123,1,30,1,null]")
        #expect(withNull == cram)
    }

    func byCardThenDate(_ events: [ReviewEvent]) -> [ReviewEvent] {
        events.sorted { (a: ReviewEvent, b: ReviewEvent) -> Bool in
            if a.cardID != b.cardID { return a.cardID.uuidString < b.cardID.uuidString }
            return a.date < b.date
        }
    }

    @Test("카드별로 묶었다가 풀면 시간순 기록이 그대로 돌아온다")
    func roundTrip() throws {
        let a = UUID(), b = UUID()
        let events = [
            ReviewEvent(cardID: a, docID: doc, date: t0, rating: 3, seconds: 4.2),
            ReviewEvent(cardID: b, docID: doc, date: t0 + 10, rating: 1, seconds: 7, cram: true),
            ReviewEvent(cardID: a, docID: doc, date: t0 + 20, rating: 4, seconds: 1.5, kind: .cover,
                        confidence: .unsure),
            ReviewEvent(cardID: b, docID: doc, date: t0 + 20, rating: 3, seconds: 2, kind: .pretest),
        ]
        let history = ReviewHistory(events: events)
        #expect(history.cards.map(\.cardID) == [a, b])
        #expect(history.cards.map(\.events.count) == [2, 2])

        let back = try decode(ReviewHistory.self, try encode(history)).events
        #expect(back.map(\.cardID) == [a, b, a, b], "같은 시각이면 카드가 처음 나온 순서")
        #expect(back.map(\.rating) == events.map(\.rating))
        #expect(back.map(\.effectiveKind) == [.review, .cram, .cover, .pretest])
        #expect(back.map(\.confidence) == [nil, nil, .unsure, nil])
        #expect(back.map(\.seconds) == [4.2, 7, 1.5, 2])
        #expect(back.map { ReviewHistory.millis($0.date) } == events.map { ReviewHistory.millis($0.date) })
        #expect(byCardThenDate(back) == byCardThenDate(events), "저장했다 읽어도 같은 값")
        // 동기화 키가 바뀌지 않아야 다른 기기 기록과 겹치지 않는다
        #expect(back.map(SyncMerge.eventKey) == events.map(SyncMerge.eventKey))
    }

    @Test("형식 2 파일을 읽어 형식 3으로 저장하면 reviewLog 대신 history 로 적힌다")
    func formatTwoToThree() throws {
        let card = makeCard(doc: doc)
        let events: [ReviewEvent] = (0..<3).map { (i: Int) -> ReviewEvent in
            let cram: Bool? = i == 1 ? true : nil
            return ReviewEvent(cardID: card.id, docID: doc, date: t0.addingTimeInterval(Double(i) * day), rating: 3,
                               seconds: 5, cram: cram)
        }
        var two = LibrarySnapshot(formatVersion: 2, cards: [card], reviewLog: events)
        let json2 = try encode(two)
        #expect(json2.contains("\"reviewLog\""))
        #expect(!json2.contains("\"history\""))

        two = try decode(LibrarySnapshot.self, json2)
        #expect(two.needsMigration)
        let report = two.migrate()
        #expect(report.from == 2)
        #expect(report.recomputed == 0, "2 → 3 은 기억 상태를 다시 계산하지 않는다")
        #expect(two.cards == [card])

        let json3 = try encode(two)
        #expect(json3.contains("\"history\""))
        #expect(!json3.contains("\"reviewLog\""))
        let three = try decode(LibrarySnapshot.self, json3)
        #expect(three.format == 3)
        #expect(three.reviewLog?.map(\.effectiveKind) == [.review, .cram, .review])
        #expect(three.reviewLog?.map(SyncMerge.eventKey) == events.map(SyncMerge.eventKey))
    }

    @Test("기록이 많아도 지우지 않고, 한 건에 30바이트 안쪽이다")
    func noTruncation() throws {
        let cards = (0..<200).map { _ in UUID() }
        // 타입을 다 적는다: 타입 없는 삼항식이 겹치는 init 과 섞이면 Xcode 26.3 의 Swift 가 타입 검사를 포기한다
        let events: [ReviewEvent] = (0..<40_000).map { (i: Int) -> ReviewEvent in
            let date: Date = t0.addingTimeInterval(Double(i) * 600)
            let rating: Int = i % 7 == 0 ? 1 : 3
            let seconds: Double = Double(i % 90) / 10
            let kind: ReviewKind = i % 11 == 0 ? .cram : .review
            return ReviewEvent(cardID: cards[i % cards.count], docID: doc, date: date, rating: rating,
                               seconds: seconds, kind: kind)
        }
        let snap = LibrarySnapshot(reviewLog: events)
        let data = try JSONEncoder().encode(snap)
        let back = try JSONDecoder().decode(LibrarySnapshot.self, from: data)
        #expect(back.reviewLog?.count == 40_000)
        #expect(data.count / events.count < 30)
    }

    @Test("동기화에서 합친 기록을 자르지 않는다")
    func syncKeepsAll() throws {
        let card = makeCard(doc: doc)
        func log(_ offset: Double, _ n: Int) -> [ReviewEvent] {
            (0..<n).map { ReviewEvent(cardID: card.id, docID: doc, date: t0 + offset + Double($0), rating: 3, seconds: 1) }
        }
        var mac = LibrarySnapshot(cards: [card], reviewLog: log(0, 12_000))
        let ipad = LibrarySnapshot(cards: [card], reviewLog: log(100_000, 12_000))
        var macLedger = SyncLedger(deviceID: "mac"), ipadLedger = SyncLedger(deviceID: "ipad")
        macLedger.observe(mac, now: t0)
        ipadLedger.observe(ipad, now: t0)
        let fromIPad = DeviceFile(deviceID: "ipad", deviceName: "iPad", savedAt: t0,
                                  library: SyncMerge.shareable(ipad), stamps: ipadLedger.stamps,
                                  tombstones: ipadLedger.tombstones,
                                  own: SyncMerge.ownCounters(of: ipad, ledger: ipadLedger))
        // 파일로 오가는 것처럼 한 번 적었다가 읽는다
        let received = try JSONDecoder().decode(DeviceFile.self, from: JSONEncoder().encode(fromIPad))
        #expect(received.format == DeviceFile.currentFormat)
        mac = SyncMerge.merge(local: mac, ledger: macLedger, remotes: [received]).library
        #expect(mac.reviewLog?.count == 24_000)
    }
}
