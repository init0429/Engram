import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// 임시 폴더로만 한다 (진짜 라이브러리는 건드리지 않는다)
@Suite("백업과 ZIP", .serialized)
struct BackupTests {
    private func tempDir(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("ZIP 쓰고 읽기: 압축, 저장, 빈 파일, 한글 이름")
    func zipRoundTrip() throws {
        let dir = tempDir("zip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.zip")
        let text = Data(String(repeating: "광합성은 빛에너지를 화학 에너지로 바꾼다. ", count: 400).utf8)
        var rng = SystemRandomNumberGenerator()
        let noise = Data((0..<5000).map { _ in UInt8.random(in: 0...255, using: &rng) })
        let zip = try ZipArchive.Writer(url: url)
        try zip.add("library.json", data: text)
        try zip.add("문서/노이즈.bin", data: noise)
        try zip.add("empty.txt", data: Data())
        try zip.add("stored.txt", data: text, compress: false)
        try zip.finish()

        let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        #expect(size < text.count * 2)   // 글자는 압축된다

        let reader = try ZipArchive.Reader(url: url)
        #expect(reader.entries.map(\.name) == ["library.json", "문서/노이즈.bin", "empty.txt", "stored.txt"])
        #expect(reader.entry(named: "library.json")?.method == 8)
        #expect(reader.entry(named: "문서/노이즈.bin")?.method == 0)   // 줄지 않으면 그대로 둔다
        #expect(try reader.data("library.json") == text)
        #expect(try reader.data("문서/노이즈.bin") == noise)
        #expect(try reader.data("empty.txt") == Data())
        #expect(try reader.data("stored.txt") == text)
        #expect(try reader.data("없는 파일") == nil)
        #expect(ZipArchive.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test("ZIP 이 아니거나 망가졌으면 알린다")
    func zipErrors() throws {
        let dir = tempDir("zipbad")
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appendingPathComponent("plain.zip")
        try Data("그냥 글자".utf8).write(to: plain)
        #expect(throws: ZipArchive.Failure.notZip) { try ZipArchive.Reader(url: plain) }

        let url = dir.appendingPathComponent("b.zip")
        let zip = try ZipArchive.Writer(url: url)
        try zip.add("a.txt", data: Data(String(repeating: "가나다", count: 300).utf8))
        try zip.finish()
        var bytes = try Data(contentsOf: url)
        bytes[40] ^= 0xFF   // 압축된 내용 한 바이트를 망가뜨린다
        try bytes.write(to: url)
        let reader = try ZipArchive.Reader(url: url)
        #expect(throws: (any Error).self) { try reader.data("a.txt") }
    }

    @Test("전체 백업을 다른 곳에 되살린다")
    func fullBackup() throws {
        let a = tempDir("backup-a"), b = tempDir("backup-b"), out = tempDir("backup-out")
        defer { for d in [a, b, out] { try? FileManager.default.removeItem(at: d) } }

        let source = Store(directory: a)
        let pdfURL = a.appendingPathComponent("생물.pdf")
        let pdfBytes = Data("%PDF-1.4 가짜 PDF 내용".utf8)
        try pdfBytes.write(to: pdfURL)
        let doc = source.addDocument(id: UUID(), title: "생물", path: pdfURL.path, pageCount: 3)
        let gone = source.addDocument(id: UUID(), title: "없어진 문서", path: a.appendingPathComponent("x.pdf").path, pageCount: 1)
        let card = Card(id: UUID(), docID: doc.id, page: 0, kind: .cloze, prompt: "광합성은 엽록체에서", answer: "엽록체")
        source.addCard(card)
        source.logReview(card, rating: .good, seconds: 4, kind: .review, at: Date())
        source.saveNow()

        let backup = out.appendingPathComponent(LibraryBackup.suggestedName())
        let manifest = try LibraryBackup.write(source, to: backup, appVersion: "1.0.0")
        #expect(manifest.cards == 1)
        #expect(manifest.reviews == 1)
        #expect(manifest.missing == ["없어진 문서"])
        #expect(try LibraryBackup.inspect(backup) == manifest)

        let target = Store(directory: b)
        let other = Card(id: UUID(), docID: UUID(), page: 0, kind: .question, prompt: "지워질 카드", answer: "답")
        target.addCard(other)
        target.saveNow()
        let report = try LibraryBackup.restore(from: backup, into: target)
        #expect(report.cards == 1)
        #expect(report.restoredFiles == 1)
        #expect(target.cards.map(\.id) == [card.id])
        #expect(target.reviewLog.count == 1)
        let restoredDoc = try #require(target.document(doc.id))
        let restoredURL = try #require(target.resolvedURL(for: restoredDoc))
        #expect(restoredURL.path.hasPrefix(b.path) || restoredURL.path.contains(b.lastPathComponent))
        #expect(try Data(contentsOf: restoredURL) == pdfBytes)
        #expect(target.document(gone.id) != nil)   // PDF 가 없던 문서도 목록에는 남는다
        // 복원 전 라이브러리를 남겨 둔다
        let safety = try #require(report.safetyCopy)
        #expect(String(decoding: try Data(contentsOf: safety), as: UTF8.self).contains("지워질 카드"))
        // 저장된 파일에서 다시 읽어도 같다
        #expect(Store(directory: b).cards.map(\.id) == [card.id])
    }

    @Test("백업 파일이 아니면 바꾸지 않는다")
    func notBackup() throws {
        let a = tempDir("notbackup"), out = tempDir("notbackup-out")
        defer { for d in [a, out] { try? FileManager.default.removeItem(at: d) } }
        let store = Store(directory: a)
        let card = Card(id: UUID(), docID: UUID(), page: 0, kind: .question, prompt: "그대로", answer: "답")
        store.addCard(card)
        let url = out.appendingPathComponent("other.zip")
        let zip = try ZipArchive.Writer(url: url)
        try zip.add("hello.txt", data: Data("hi".utf8))
        try zip.finish()
        #expect(throws: LibraryBackup.Failure.notBackup) { try LibraryBackup.restore(from: url, into: store) }
        #expect(store.cards.map(\.id) == [card.id])
    }

    @Test("자동 백업: 하루 한 번, 최근 것만 남기고, 그날로 되돌린다")
    func autoBackup() throws {
        let a = tempDir("auto")
        defer { try? FileManager.default.removeItem(at: a) }
        let store = Store(directory: a)
        #expect(LibraryBackup.autoBackup(store) == nil)   // 아직 저장한 적이 없다
        let first = Card(id: UUID(), docID: UUID(), page: 0, kind: .question, prompt: "첫째 날", answer: "답")
        store.addCard(first)
        store.saveNow()
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(LibraryBackup.autoBackup(store, now: start, keep: 3) != nil)
        #expect(LibraryBackup.autoBackup(store, now: start.addingTimeInterval(60), keep: 3) == nil)   // 같은 날은 한 번
        store.addCard(Card(id: UUID(), docID: UUID(), page: 0, kind: .question, prompt: "둘째 날", answer: "답"))
        store.saveNow()
        for i in 1...4 { LibraryBackup.autoBackup(store, now: start.addingTimeInterval(Double(i) * day), keep: 3) }
        let list = LibraryBackup.autoBackups(store)
        #expect(list.count == 3)
        #expect(list.map(\.day) == list.map(\.day).sorted(by: >))
        #expect(list.allSatisfy { $0.size > 0 })

        // 첫날 백업은 지워졌으니, 남은 것 중 가장 오래된 것으로 되돌려도 둘째 날 카드가 있다
        let oldest = try #require(list.last)
        store.addCard(Card(id: UUID(), docID: UUID(), page: 0, kind: .question, prompt: "되돌리면 사라질 카드", answer: "답"))
        store.saveNow()
        let report = try LibraryBackup.restoreAuto(oldest, into: store)
        #expect(report.cards == 2)
        #expect(!store.cards.contains { $0.prompt == "되돌리면 사라질 카드" })
        #expect(report.safetyCopy != nil)
    }
}
