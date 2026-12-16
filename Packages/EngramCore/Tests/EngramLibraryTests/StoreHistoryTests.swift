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

    @Test("처음부터 다시 하면 그때를 적고, 예전에 초기화한 카드는 다시 열 때 기준을 적는다")
    func resetMarksBaseline() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        let doc = UUID()
        store.addImported(id: doc, title: "생물", pdfURL: dir.appendingPathComponent("x.pdf"), pageCount: 1,
                          source: SourceInfo(kind: "pdf", files: [], importedAt: Date()))
        let start = Date(timeIntervalSince1970: 1_772_442_000)
        var card = Card(id: UUID(), docID: doc, page: 0, kind: .cloze, prompt: "광합성이란 무엇인가.", answer: "광합성")
        store.addCard(card)
        for i in 0..<3 {
            let at = start.addingTimeInterval(Double(i) * 86_400)
            card.srs = Scheduler.schedule(card, .good, now: at, retention: FSRS.defaultRetention)
            store.updateCard(card)
            store.logReview(card, rating: .good, seconds: 2, kind: .review, at: at)
        }
        store.resetCard(card.id)
        #expect(store.cards[0].srs.reps == 0)
        #expect(store.cards[0].resetAt != nil)

        // v0.12 전 파일처럼 초기화한 때를 지우고 저장한 다음 다시 연다
        var legacy = store.cards[0]
        legacy.resetAt = nil
        store.updateCard(legacy)
        store.saveNow()
        let reopened = Store(directory: dir)
        #expect(reopened.cards[0].srs.reps == 0)
        #expect(reopened.cards[0].resetAt == start.addingTimeInterval(2 * 86_400))
        // 그 카드는 합칠 때 예전 기록을 다시 풀지 않는다
        let replayed = ScheduleReplay.reconcile(reopened.cards[0], events: reopened.reviewLog, retention: FSRS.defaultRetention)
        #expect(replayed == reopened.cards[0])
    }
}
