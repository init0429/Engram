import EngramCore
import Foundation
import PDFKit
import Testing
@testable import EngramLibrary

/// 임시 폴더로만 한다 (진짜 라이브러리는 건드리지 않는다). Anki 파일도 테스트 안에서 만든다.
@Suite("Anki 덱 가져오기·내보내기", .serialized)
struct AnkiPackageTests {
    private func tempDir(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Anki 예전 형식 덱을 직접 만든다: 기본(앞뒤 뒤집기 포함), 빈칸, 그림, 보류, 하위 덱
    private func makeDeck(at url: URL, crt: Date) throws {
        let dir = url.deletingLastPathComponent()
        let dbURL = dir.appendingPathComponent("collection-\(UUID().uuidString).anki2")
        let db = try SQLiteDB(path: dbURL.path, readOnly: false)
        try db.exec(AnkiPackage.schema)
        let basic: [String: Any] = [
            "id": 11, "name": "Basic (and reversed card)", "type": 0,
            "flds": [["name": "Front", "ord": 0], ["name": "Back", "ord": 1]],
            "tmpls": [["ord": 0, "qfmt": "{{Front}}", "afmt": "{{FrontSide}}<hr id=answer>{{Back}}"],
                      ["ord": 1, "qfmt": "{{Back}}", "afmt": "{{FrontSide}}<hr id=answer>{{Front}}"]],
        ]
        let cloze: [String: Any] = [
            "id": 12, "name": "Cloze", "type": 1,
            "flds": [["name": "Text", "ord": 0], ["name": "Back Extra", "ord": 1]],
            "tmpls": [["ord": 0, "qfmt": "{{cloze:Text}}", "afmt": "{{cloze:Text}}<br>{{Back Extra}}"]],
        ]
        let decks: [String: Any] = ["1": ["id": 1, "name": "Default"], "100": ["id": 100, "name": "생물::세포"]]
        try db.run("INSERT INTO col VALUES(1,?,0,0,11,0,0,0,'{}',?,?,'{}','{}')", [
            .int(Int64(crt.timeIntervalSince1970)), .text(AnkiPackage.jsonText(["11": basic, "12": cloze])),
            .text(AnkiPackage.jsonText(decks)),
        ])
        func note(_ id: Int64, _ mid: Int64, _ fields: [String]) throws {
            try db.run("INSERT INTO notes VALUES(?,?,?,0,0,'',?,'',0,0,'')",
                       [.int(id), .text("g\(id)"), .int(mid), .text(fields.joined(separator: "\u{1F}"))])
        }
        func card(_ id: Int64, nid: Int64, did: Int64, ord: Int64, type: Int64 = 0, queue: Int64 = 0, due: Int64 = 0,
                  ivl: Int64 = 0, factor: Int64 = 0) throws {
            try db.run("INSERT INTO cards VALUES(?,?,?,?,0,0,?,?,?,?,?,3,0,0,0,0,0,'')",
                       [.int(id), .int(nid), .int(did), .int(ord), .int(type), .int(queue), .int(due), .int(ivl), .int(factor)])
        }
        try note(1, 11, ["미토콘드리아", "세포 호흡이 일어나는 곳<br>&amp; ATP 생산"])
        try card(1, nid: 1, did: 100, ord: 0, type: 2, queue: 2, due: 30, ivl: 12, factor: 2300)
        try card(2, nid: 1, did: 100, ord: 1, type: 2, queue: -1, due: 31, ivl: 5, factor: 2500)
        try note(2, 12, ["{{c1::엽록체}}에서 {{c2::광합성}}이 일어난다", "식물 세포"])
        try card(3, nid: 2, did: 100, ord: 0)
        try card(4, nid: 2, did: 100, ord: 1)
        try note(3, 11, ["<img src=\"cell.png\">", "세포 그림"])
        try card(5, nid: 3, did: 1, ord: 0)   // 앞면이 그림뿐이라 건너뛴다
        try card(6, nid: 3, did: 1, ord: 1)   // 뒤집은 쪽은 글자가 있다
        let zip = try ZipArchive.Writer(url: url)
        try zip.add("collection.anki2", data: try Data(contentsOf: dbURL))
        try zip.add("media", data: Data("{}".utf8))
        try zip.finish()
    }

    @Test("Anki 덱을 읽어 덱마다 문서와 카드로 넣는다")
    func importDeck() throws {
        let dir = tempDir("anki-in")
        defer { try? FileManager.default.removeItem(at: dir) }
        let crt = Date(timeIntervalSince1970: 1_750_000_000)
        let apkg = dir.appendingPathComponent("생물.apkg")
        try makeDeck(at: apkg, crt: crt)

        let parsed = try AnkiPackage.parse(apkg)
        #expect(parsed.decks.map(\.name) == ["Default", "생물::세포"])
        #expect(parsed.skipped == 1)
        #expect(parsed.withMedia == 2)

        let store = Store(directory: dir.appendingPathComponent("lib"))
        let now = crt.addingTimeInterval(20 * 86_400)
        let report = try AnkiPackage.importPackage(apkg, into: store, now: now)
        #expect(report.documents.count == 2)
        #expect(report.cards == 5)
        #expect(report.scheduled == 2)
        #expect(report.suspended == 1)

        let docs = report.documents.compactMap { store.document($0) }
        #expect(docs.map(\.title).sorted() == ["Anki · Default", "Anki · 생물 › 세포"])
        for doc in docs {
            let url = try #require(store.resolvedURL(for: doc))
            #expect(url.resolvingSymlinksInPath().path.hasPrefix(store.directory.resolvingSymlinksInPath().path))
            let pdf = try #require(PDFDocument(url: url))
            #expect(pdf.pageCount == doc.pageCount)
            #expect(pdf.string?.contains("1.") == true)
        }
        let cards = store.cards
        let front = try #require(cards.first { $0.prompt == "미토콘드리아" })
        #expect(front.kind == .question)
        #expect(front.answer == "세포 호흡이 일어나는 곳\n& ATP 생산")
        #expect(front.srs.phase == .review)
        #expect(front.srs.due == crt.addingTimeInterval(30 * 86_400))
        #expect(front.srs.stability == 12)
        let reversed = try #require(cards.first { $0.answer == "미토콘드리아" })
        #expect(reversed.isSuspended)
        let c1 = try #require(cards.first { $0.answer == "엽록체" })
        #expect(c1.kind == .cloze)
        #expect(c1.prompt == "엽록체에서 광합성이 일어난다")
        #expect(c1.note == "식물 세포")
        #expect(c1.srs.phase == .new)
        #expect(cards.contains { $0.answer == "광합성" })
        #expect(cards.contains { $0.prompt == "세포 그림" })

        // 같은 파일을 또 가져오면 알린다
        do {
            try AnkiPackage.importPackage(apkg, into: store, now: now)
            Issue.record("같은 파일을 두 번 가져왔다")
        } catch let AnkiPackage.Failure.alreadyImported(title) {
            #expect(title.hasPrefix("Anki · "))
        }
        #expect(store.cards.count == 5)
        // 일정을 이어 가지 않으면 모두 새 카드
        let fresh = Store(directory: dir.appendingPathComponent("lib2"))
        let r2 = try AnkiPackage.importPackage(apkg, into: fresh, keepSchedule: false, now: now)
        #expect(r2.scheduled == 0)
        #expect(fresh.cards.allSatisfy { $0.srs.phase == .new })
    }

    @Test("내보낸 덱을 다시 가져오면 글자와 일정이 같다")
    func roundTrip() throws {
        let dir = tempDir("anki-out")
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let doc = UUID()
        var q = Card(id: UUID(), docID: doc, page: 0, kind: .question, prompt: "세포막의 구조는?", answer: "인지질 이중층",
                     note: "유동 모자이크 모델")
        q.srs = SRSState(phase: .review, due: now.addingTimeInterval(5 * 86_400), stability: 9, difficulty: 6, reps: 4,
                         lapses: 1, lastReview: now.addingTimeInterval(-4 * 86_400))
        let c = Card(id: UUID(), docID: doc, page: 1, kind: .cloze, mark: .key, prompt: "DNA 는 이중 나선 구조다",
                     answer: "이중 나선")
        let picture = Card(id: UUID(), docID: doc, page: 2, kind: .occlusion, prompt: "", answer: "",
                           rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let apkg = dir.appendingPathComponent("out.apkg")
        let report = try AnkiPackage.export([q, c, picture], title: { _ in "생명과학 1" }, to: apkg, now: now)
        #expect(report.notes == 2)
        #expect(report.skipped == 1)   // 그림을 주지 않았다

        // 그림을 주면 그림 카드도 옮긴다
        let withImages = dir.appendingPathComponent("img.apkg")
        let r2 = try AnkiPackage.export([picture], title: { _ in "생명과학 1" },
                                        images: { _ in (Data([1, 2, 3]), Data([4, 5])) }, to: withImages, now: now)
        #expect(r2.notes == 1)
        #expect(r2.images == 2)
        let media = try ZipArchive.Reader(url: withImages)
        #expect(try media.data("0") == Data([1, 2, 3]))
        #expect(String(decoding: try #require(try media.data("media")), as: UTF8.self).contains("-q.png"))

        // 만든 모음이 Anki 예전 형식 표를 다 갖췄는지
        let zip = try ZipArchive.Reader(url: apkg)
        let dbFile = dir.appendingPathComponent("check.anki2")
        try #require(try zip.data("collection.anki2")).write(to: dbFile)
        let db = try SQLiteDB(path: dbFile.path, readOnly: true)
        #expect(try db.tableNames().isSuperset(of: ["col", "notes", "cards", "revlog", "graves"]))
        #expect(try db.query("SELECT ver FROM col").first?["ver"]?.int == 11)
        let notes = try db.query("SELECT guid, mid, flds, csum FROM notes ORDER BY id")
        #expect(notes.count == 2)
        #expect(notes[0]["guid"]?.text == q.id.uuidString)
        #expect(notes[1]["flds"]?.text?.hasPrefix("DNA 는 {{c1::이중 나선}} 구조다") == true)
        #expect(notes[0]["csum"]?.int == AnkiPackage.checksum("세포막의 구조는?"))

        let back = Store(directory: dir.appendingPathComponent("lib"))
        let imported = try AnkiPackage.importPackage(apkg, into: back, now: now)
        #expect(imported.cards == 2)
        let q2 = try #require(back.cards.first { $0.kind == .question })
        #expect(q2.prompt == "세포막의 구조는?")
        #expect(q2.answer == "인지질 이중층\n\n유동 모자이크 모델")
        #expect(q2.srs.phase == .review)
        #expect(abs(q2.srs.due.timeIntervalSince(q.srs.due)) <= 86_400)
        #expect(q2.srs.stability == 9)
        #expect(abs(q2.srs.difficulty - 6) < 0.2)
        let c2 = try #require(back.cards.first { $0.kind == .cloze })
        #expect(c2.prompt == c.prompt)
        #expect(c2.answer == "이중 나선")
        #expect(c2.srs.phase == .new)
    }

    @Test("새 형식만 있거나 Anki 파일이 아니면 알린다")
    func errors() throws {
        let dir = tempDir("anki-bad")
        defer { try? FileManager.default.removeItem(at: dir) }
        let newer = dir.appendingPathComponent("new.apkg")
        let zip = try ZipArchive.Writer(url: newer)
        try zip.add("collection.anki2", data: Data("dummy".utf8))
        try zip.add("collection.anki21b", data: Data([0x28, 0xB5, 0x2F, 0xFD]))
        try zip.finish()
        #expect(throws: AnkiPackage.Failure.newFormatOnly) { try AnkiPackage.parse(newer) }

        let other = dir.appendingPathComponent("x.apkg")
        let z2 = try ZipArchive.Writer(url: other)
        try z2.add("hello.txt", data: Data("hi".utf8))
        try z2.finish()
        #expect(throws: AnkiPackage.Failure.notAnki) { try AnkiPackage.parse(other) }

        let text = dir.appendingPathComponent("t.apkg")
        try Data("not a zip".utf8).write(to: text)
        #expect(throws: AnkiPackage.Failure.notAnki) { try AnkiPackage.parse(text) }
    }
}
