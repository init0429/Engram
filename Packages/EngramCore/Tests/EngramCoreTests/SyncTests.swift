import Foundation
import Testing
@testable import EngramCore

@Suite("iCloud 동기화 병합")
struct SyncTests {
    let docA = UUID(), docB = UUID()

    func doc(_ id: UUID, _ title: String, path: String = "/Users/me/\(UUID().uuidString).pdf") -> DocumentRecord {
        DocumentRecord(id: id, title: title, path: path, bookmark: Data([1, 2, 3]), pageCount: 10)
    }

    /// 기기 하나: 라이브러리와 장부를 들고, 저장하면 기기 파일을 내놓는다
    struct Device {
        var library: LibrarySnapshot
        var ledger: SyncLedger
        var name: String

        init(_ name: String, library: LibrarySnapshot = LibrarySnapshot()) {
            self.name = name
            self.library = library
            self.ledger = SyncLedger(deviceID: name)
        }

        mutating func save(at now: Date) -> DeviceFile {
            ledger.observe(library, now: now)
            let shared = SyncMerge.shareable(library)
            return DeviceFile(deviceID: name, deviceName: name, savedAt: now, library: shared,
                              stamps: ledger.stamps, tombstones: ledger.tombstones,
                              own: SyncMerge.ownCounters(of: library, ledger: ledger))
        }

        @discardableResult
        mutating func receive(_ files: [DeviceFile], at now: Date) -> SyncMergeResult {
            ledger.observe(library, now: now)
            let r = SyncMerge.merge(local: library, ledger: ledger, remotes: files)
            library = r.library
            ledger = r.ledger
            return r
        }
    }

    @Test("새 문서·카드가 다른 기기로 가고, 경로와 북마크는 그 기기 것을 쓴다")
    func newRecordsArrive() {
        var mac = Device("mac", library: LibrarySnapshot(documents: [doc(docA, "생물")],
                                                       cards: [makeCard(doc: docA, page: 1)]))
        var ipad = Device("ipad")
        let file = mac.save(at: t0)
        let r = ipad.receive([file], at: t0 + 10)
        #expect(r.changed)
        #expect(r.arrivedDocuments == [docA])
        #expect(ipad.library.documents.map(\.title) == ["생물"])
        #expect(ipad.library.documents[0].path == "")
        #expect(ipad.library.documents[0].bookmark == nil)
        #expect(ipad.library.cards.count == 1)

        // 받은 것을 다시 저장해도 이 기기가 고친 것으로 치지 않는다 (서로 주고받으며 끝없이 바뀌지 않게)
        let before = ipad.ledger.stamps
        _ = ipad.save(at: t0 + 20)
        #expect(ipad.ledger.stamps == before)
        // 맥으로 다시 돌아가도 아무것도 안 바뀐다
        let back = mac.receive([ipad.save(at: t0 + 30)], at: t0 + 40)
        #expect(!back.changed)
        #expect(mac.library.documents[0].path.hasPrefix("/Users/me/"))
    }

    @Test("같은 카드를 두 기기에서 고치면 나중에 고친 것이 이긴다")
    func lastWriterWins() {
        let card = makeCard(doc: docA, page: 1)
        let base = LibrarySnapshot(documents: [doc(docA, "생물")], cards: [card])
        var mac = Device("mac", library: base)
        var ipad = Device("ipad")
        ipad.receive([mac.save(at: t0)], at: t0)

        // iPad 에서 먼저, 맥에서 나중에 고친다
        ipad.library.cards[0].note = "iPad 메모"
        let fromIPad = ipad.save(at: t0 + 100)
        mac.library.cards[0].note = "맥 메모"
        let fromMac = mac.save(at: t0 + 200)

        mac.receive([fromIPad], at: t0 + 300)
        ipad.receive([fromMac], at: t0 + 300)
        #expect(mac.library.cards[0].note == "맥 메모")
        #expect(ipad.library.cards[0].note == "맥 메모")
    }

    @Test("지운 기록은 되살아나지 않고, 문서를 지우면 그 카드도 사라진다")
    func deletions() {
        let base = LibrarySnapshot(documents: [doc(docA, "생물"), doc(docB, "화학")],
                                   cards: [makeCard(doc: docA, page: 1), makeCard(doc: docB, page: 2)])
        var mac = Device("mac", library: base)
        var ipad = Device("ipad")
        ipad.receive([mac.save(at: t0)], at: t0)
        let oldIPad = ipad.save(at: t0 + 1)

        // 맥에서 화학 문서와 카드를 지운다
        mac.library.documents.removeAll { $0.id == docB }
        mac.library.cards.removeAll { $0.docID == docB }
        let fromMac = mac.save(at: t0 + 100)
        #expect(fromMac.tombstones[SyncKeys.document(docB)] == t0 + 100)

        // 맥이 iPad 의 예전 파일을 받아도 되살아나지 않는다
        mac.receive([oldIPad], at: t0 + 110)
        #expect(mac.library.documents.map(\.id) == [docA])
        #expect(mac.library.cards.allSatisfy { $0.docID == docA })

        // iPad 도 지운다
        ipad.receive([fromMac], at: t0 + 120)
        #expect(ipad.library.documents.map(\.id) == [docA])
        #expect(ipad.library.cards.count == 1)
        // 지운 걸 받은 기기가 다시 지운 표시를 새로 만들지 않는다
        let again = ipad.save(at: t0 + 130)
        #expect(again.tombstones[SyncKeys.document(docB)] == t0 + 100)
    }

    @Test("지운 뒤에 다른 기기에서 고쳤으면 고친 것이 남는다")
    func editAfterDelete() {
        var mac = Device("mac", library: LibrarySnapshot(documents: [doc(docA, "생물")]))
        var ipad = Device("ipad")
        ipad.receive([mac.save(at: t0)], at: t0)

        mac.library.documents.removeAll()
        let fromMac = mac.save(at: t0 + 100)
        ipad.library.documents[0].title = "생물 II"
        let fromIPad = ipad.save(at: t0 + 200)

        mac.receive([fromIPad], at: t0 + 300)
        ipad.receive([fromMac], at: t0 + 300)
        #expect(mac.library.documents.map(\.title) == ["생물 II"])
        #expect(ipad.library.documents.map(\.title) == ["생물 II"])
    }

    @Test("복습 기록은 합치고, 하루 기록은 기기마다 쌓은 몫을 더한다")
    func logsAndCounters() {
        let card = makeCard(doc: docA, page: 1)
        var mac = Device("mac", library: LibrarySnapshot(documents: [doc(docA, "생물")], cards: [card],
                                                       activity: ["2026-12-01": 3], newIntroduced: ["2026-12-01": 1],
                                                       studySeconds: ["2026-12-01": 600]))
        var ipad = Device("ipad")
        ipad.receive([mac.save(at: t0)], at: t0)
        #expect(ipad.library.activity == ["2026-12-01": 3])

        // 같은 날 두 기기에서 복습한다
        let e1 = ReviewEvent(cardID: card.id, docID: docA, date: t0 + 50, rating: 3, seconds: 5)
        let e2 = ReviewEvent(cardID: card.id, docID: docA, date: t0 + 60, rating: 1, seconds: 8)
        mac.library.reviewLog = [e1]
        mac.library.activity["2026-12-02", default: 0] += 1
        ipad.library.reviewLog = [e2]
        ipad.library.activity["2026-12-02", default: 0] += 2
        ipad.library.studySeconds?["2026-12-02", default: 0] += 120

        let fromMac = mac.save(at: t0 + 100)
        let fromIPad = ipad.save(at: t0 + 100)
        #expect(fromIPad.own.reviews == ["2026-12-02": 2])
        mac.receive([fromIPad], at: t0 + 200)
        ipad.receive([fromMac], at: t0 + 200)

        for d in [mac, ipad] {
            #expect(d.library.activity == ["2026-12-01": 3, "2026-12-02": 3])
            #expect(d.library.studySeconds == ["2026-12-01": 600, "2026-12-02": 120])
            #expect(d.library.reviewLog?.map(\.rating) == [3, 1])
        }

        // 다시 주고받아도 두 번 더하지 않는다
        mac.receive([ipad.save(at: t0 + 300)], at: t0 + 300)
        #expect(mac.library.activity["2026-12-02"] == 3)
        #expect(mac.library.reviewLog?.count == 2)
    }

    /// 복습 화면이 하는 일: 일정을 다음으로 넘기고 기록을 남긴다
    static func review(_ device: inout Device, at now: Date, _ rating: Rating) {
        var card = device.library.cards[0]
        card.srs = Scheduler.schedule(card, rating, now: now, retention: FSRS.defaultRetention)
        device.library.cards[0] = card
        let e = ReviewEvent(cardID: card.id, docID: card.docID, date: now, rating: rating.rawValue, seconds: 4, kind: .review)
        device.library.reviewLog = (device.library.reviewLog ?? []) + [e]
    }

    @Test("두 기기에서 번갈아 복습하면 어느 쪽 복습도 일정에서 빠지지 않는다")
    func alternatingReviews() {
        let card = makeCard(doc: docA, page: 1, phase: .new)
        var mac = Device("mac", library: LibrarySnapshot(documents: [doc(docA, "생물")], cards: [card]))
        var ipad = Device("ipad")
        ipad.receive([mac.save(at: t0)], at: t0)

        // 주고받기 전에 두 기기에서 따로 복습한다: 맥이 먼저, iPad 가 나중
        Self.review(&mac, at: t0 + 100, .good)
        let fromMac = mac.save(at: t0 + 150)
        Self.review(&ipad, at: t0 + 200, .again)
        let fromIPad = ipad.save(at: t0 + 250)
        mac.receive([fromIPad], at: t0 + 300)
        ipad.receive([fromMac], at: t0 + 300)

        var expected = card
        for (at, rating) in [(t0 + 100, Rating.good), (t0 + 200, .again)] {
            expected.srs = Scheduler.schedule(expected, rating, now: at, retention: FSRS.defaultRetention)
        }
        for d in [mac, ipad] {
            #expect(d.library.cards[0].srs.reps == 2)
            #expect(d.library.cards[0].srs == expected.srs)
        }

        // 다시 푼 일정은 이 기기가 고친 것으로 치지 않아서, 주고받기가 끝없이 이어지지 않는다
        let stamps = mac.ledger.stamps
        let again = mac.receive([ipad.save(at: t0 + 400)], at: t0 + 400)
        #expect(!again.changed)
        _ = mac.save(at: t0 + 500)
        #expect(mac.ledger.stamps == stamps)

        // 이어서 맥에서 복습하고, 그사이 iPad 는 메모만 고친다 (맥 복습을 받기 전)
        Self.review(&mac, at: t0 + 2 * day, .good)
        let macAgain = mac.save(at: t0 + 2 * day + 10)
        ipad.library.cards[0].note = "iPad 메모"
        let ipadNote = ipad.save(at: t0 + 2 * day + 20)
        mac.receive([ipadNote], at: t0 + 2 * day + 30)
        ipad.receive([macAgain], at: t0 + 2 * day + 30)
        expected.srs = Scheduler.schedule(expected, .good, now: t0 + 2 * day, retention: FSRS.defaultRetention)
        for d in [mac, ipad] {
            #expect(d.library.cards[0].note == "iPad 메모")
            #expect(d.library.cards[0].srs == expected.srs)
        }
    }

    @Test("튜토리얼 연습 문서는 주고받지 않는다")
    func practiceStaysLocal() {
        let tutorial = DocumentRecord(id: docB, title: "튜토리얼", path: "/x/Engram/Engram 튜토리얼.pdf",
                                      pageCount: 3, isPractice: true)
        var mac = Device("mac", library: LibrarySnapshot(documents: [doc(docA, "생물"), tutorial],
                                                       cards: [makeCard(doc: docB, page: 0)]))
        let file = mac.save(at: t0)
        #expect(file.library.documents.map(\.id) == [docA])
        #expect(file.library.cards.isEmpty)
        var ipad = Device("ipad")
        ipad.receive([file], at: t0)
        #expect(ipad.library.documents.map(\.id) == [docA])
        // 맥에 남아 있는 연습 문서는 지워지지 않는다
        mac.receive([ipad.save(at: t0 + 1)], at: t0 + 2)
        #expect(Set(mac.library.documents.map(\.id)) == [docA, docB])
    }

    @Test("지문은 내용이 같으면 늘 같다")
    func fingerprintStable() {
        var d = doc(docA, "생물")
        d.pageSeconds = [3: 10, 1: 20, 2: 30]
        var e = d
        e.pageSeconds = [2: 30, 3: 10, 1: 20]
        #expect(SyncKeys.fingerprint(SyncKeys.shared(d)) == SyncKeys.fingerprint(SyncKeys.shared(e)))
        e.path = "/somewhere/else.pdf"
        #expect(SyncKeys.fingerprint(SyncKeys.shared(d)) == SyncKeys.fingerprint(SyncKeys.shared(e)))
        e.title = "화학"
        #expect(SyncKeys.fingerprint(SyncKeys.shared(d)) != SyncKeys.fingerprint(SyncKeys.shared(e)))
    }

    @Test("PDF 파일: 한쪽만 고쳤으면 그쪽으로, 양쪽 다 고쳤으면 충돌")
    func pdfPlan() {
        let last = PDFSyncState(local: t0, remote: t0 + 5)
        #expect(PDFSync.plan(local: t0, remote: t0 + 5, last: last) == .none)
        #expect(PDFSync.plan(local: t0 + 0.4, remote: t0 + 5, last: last) == .none)
        #expect(PDFSync.plan(local: t0 + 60, remote: t0 + 5, last: last) == .upload)
        #expect(PDFSync.plan(local: t0, remote: t0 + 90, last: last) == .download)
        #expect(PDFSync.plan(local: t0 + 60, remote: t0 + 90, last: last) == .conflict)
        #expect(PDFSync.plan(local: t0, remote: nil, last: nil) == .upload)
        #expect(PDFSync.plan(local: nil, remote: t0, last: nil) == .download)
        #expect(PDFSync.plan(local: t0 + 10, remote: t0, last: nil) == .upload)
        #expect(PDFSync.plan(local: t0, remote: t0 + 10, last: nil) == .download)
    }
}
