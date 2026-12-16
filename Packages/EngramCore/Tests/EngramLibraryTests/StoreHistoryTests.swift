import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

@Suite("라이브러리 복습 기록")
struct StoreHistoryTests {
    @Test("15,000건이 넘어도 지우지 않고, 종류·확신도가 다시 열어도 남는다")
    func keepsEverything() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        let doc = UUID()
        store.addImported(id: doc, title: "생물", pdfURL: dir.appendingPathComponent("x.pdf"), pageCount: 1,
                          source: SourceInfo(kind: "pdf", files: [], importedAt: Date()))
        let card = Card(id: UUID(), docID: doc, page: 0, kind: .cloze, prompt: "광합성이란 무엇인가.", answer: "광합성")
        store.addCard(card)
        let start = Date(timeIntervalSince1970: 1_772_442_000)
        for i in 0..<16_000 {
            let kind: ReviewKind = i == 0 ? .pretest : .review
            let confidence: Confidence? = i == 1 ? .sure : nil
            store.logReview(card, rating: .good, seconds: 2, kind: kind, confidence: confidence,
                            at: start.addingTimeInterval(Double(i) * 60))
        }
        store.saveNow()

        let reopened = Store(directory: dir)
        #expect(reopened.reviewLog.count == 16_000)
        #expect(reopened.reviewLog.first?.effectiveKind == .pretest)
        #expect(reopened.reviewLog[1].confidence == .sure)

        let json = try String(contentsOf: dir.appendingPathComponent("library.json"), encoding: .utf8)
        #expect(json.contains("\"history\""))
        #expect(!json.contains("\"reviewLog\""))
    }
}
