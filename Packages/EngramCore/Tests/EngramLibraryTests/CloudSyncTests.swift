import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// 임시 폴더를 iCloud 컨테이너처럼 써서 맥 두 대를 흉내 낸다
@Suite("iCloud 동기화 파일 주고받기", .serialized)
struct CloudSyncTests {
    let base: URL
    let cloud: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("engram-sync-\(UUID().uuidString)")
        cloud = base.appendingPathComponent("cloud/Engram")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
    }

    func device(_ name: String) -> (Store, CloudSync) {
        let dir = base.appendingPathComponent(name)
        let store = Store(directory: dir)
        let sync = CloudSync(store: store, mode: .mirror, localDirectory: dir)
        sync.deviceName = name
        sync.attach(root: cloud, syncOnSave: false)
        return (store, sync)
    }

    func writePDF(_ text: String, to url: URL, at date: Date) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("%PDF-1.4 \(text)".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func contents(_ url: URL?) -> String? {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    @Test("문서·카드·PDF 가 다른 맥으로 가고, 고친 PDF 가 되돌아온다")
    func roundTrip() throws {
        let (storeA, syncA) = device("A")
        let (storeB, syncB) = device("B")
        let t = Date(timeIntervalSince1970: 1_780_000_000)

        // A 에서 문서를 가져와 카드를 만든다
        let pdfA = base.appendingPathComponent("A-files/생물.pdf")
        try writePDF("A-1", to: pdfA, at: t)
        let id = UUID()
        storeA.addImported(id: id, title: "생물", pdfURL: pdfA, pageCount: 3, source: SourceInfo(kind: "pdf", files: [], importedAt: t))
        storeA.addCard(Card(id: UUID(), docID: id, page: 0, kind: .cloze, prompt: "광합성이란 무엇인가.", answer: "광합성"))
        syncA.syncBlocking(now: t + 10)

        // B 가 받는다: 문서 목록, 카드, 그리고 PDF 는 B 의 Documents 폴더로
        syncB.syncBlocking(now: t + 20)
        #expect(storeB.documents.map(\.title) == ["생물"])
        #expect(storeB.cards.count == 1)
        #expect(syncB.otherDevices == ["A"])
        let docB = try #require(storeB.document(id))
        let pdfB = try #require(storeB.resolvedURL(for: docB))
        #expect(pdfB.resolvingSymlinksInPath().path.hasPrefix(base.appendingPathComponent("B/Documents").resolvingSymlinksInPath().path))
        #expect(contents(pdfB) == "%PDF-1.4 A-1")

        // 다시 맞춰도 아무것도 바뀌지 않는다
        let before = storeB.snapshot
        syncB.syncBlocking(now: t + 30)
        #expect(storeB.snapshot == before)

        // B 에서 필기한다 (PDF 가 바뀐다) → A 로 돌아온다
        try writePDF("B-2", to: pdfB, at: t + 100)
        syncB.syncBlocking(now: t + 110)
        syncA.syncBlocking(now: t + 120)
        #expect(contents(pdfA) == "%PDF-1.4 B-2")
        let docA = try #require(storeA.document(id))
        #expect(storeA.resolvedURL(for: docA)?.resolvingSymlinksInPath() == pdfA.resolvingSymlinksInPath())
    }

    @Test("양쪽에서 같은 PDF 를 고치면 나중 것을 쓰고 다른 쪽은 백업한다")
    func pdfConflict() throws {
        let (storeA, syncA) = device("A")
        let (storeB, syncB) = device("B")
        let t = Date(timeIntervalSince1970: 1_780_000_000)
        let pdfA = base.appendingPathComponent("A-files/화학.pdf")
        try writePDF("base", to: pdfA, at: t)
        let id = UUID()
        storeA.addImported(id: id, title: "화학", pdfURL: pdfA, pageCount: 1, source: SourceInfo(kind: "pdf", files: [], importedAt: t))
        syncA.syncBlocking(now: t + 1)
        syncB.syncBlocking(now: t + 2)
        let docB = try #require(storeB.document(id))
        let pdfB = try #require(storeB.resolvedURL(for: docB))

        try writePDF("A-edit", to: pdfA, at: t + 50)
        try writePDF("B-edit", to: pdfB, at: t + 60)
        syncA.syncBlocking(now: t + 70)     // A 가 먼저 올린다
        syncB.syncBlocking(now: t + 80)     // B: 양쪽 다 고침 → B 가 더 나중 → B 것을 올리고 A 것은 백업

        #expect(contents(pdfB) == "%PDF-1.4 B-edit")
        let backups = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("B/Backups").path)
        #expect(backups.count == 1)
        #expect(backups.first?.hasPrefix("화학 (다른 기기") == true)

        syncA.syncBlocking(now: t + 90)
        #expect(contents(pdfA) == "%PDF-1.4 B-edit")
    }

    @Test("한 맥에서 지운 문서는 다른 맥에서도 목록에서 빠지고 iCloud 사본도 치운다")
    func deleteDocument() throws {
        let (storeA, syncA) = device("A")
        let (storeB, syncB) = device("B")
        let t = Date(timeIntervalSince1970: 1_780_000_000)
        let pdfA = base.appendingPathComponent("A-files/지구과학.pdf")
        try writePDF("x", to: pdfA, at: t)
        let id = UUID()
        storeA.addImported(id: id, title: "지구과학", pdfURL: pdfA, pageCount: 1, source: SourceInfo(kind: "pdf", files: [], importedAt: t))
        syncA.syncBlocking(now: t + 1)
        syncB.syncBlocking(now: t + 2)
        #expect(storeB.documents.count == 1)

        storeA.removeDocument(id)
        syncA.syncBlocking(now: t + 10)
        #expect(!FileManager.default.fileExists(atPath: CloudSync.pdfURL(root: cloud, id).path))
        // A 가 지운 건 사용자 파일이 아니라 라이브러리 목록이다
        #expect(FileManager.default.fileExists(atPath: pdfA.path))

        syncB.syncBlocking(now: t + 20)
        #expect(storeB.documents.isEmpty)
    }
}
