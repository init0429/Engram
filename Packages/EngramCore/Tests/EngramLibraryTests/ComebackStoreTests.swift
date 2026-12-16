import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// 임시 폴더의 저장소로만 한다 (진짜 라이브러리는 건드리지 않는다)
@Suite("복귀 모드 (저장소)", .serialized)
struct ComebackStoreTests {
    @Test("5일 쉬고 돌아오면 밀린 복습을 나눠 내고, 그만두면 다 낸다")
    func comeback() throws {
        let settings = StudySettings.shared
        let saved = settings.comeback
        defer { settings.comeback = saved }
        settings.comeback = nil

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-comeback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        let doc = UUID()
        store.addImported(id: doc, title: "역사", pdfURL: dir.appendingPathComponent("x.pdf"), pageCount: 1,
                          source: SourceInfo(kind: "pdf", files: [], importedAt: Date()))
        let now = Date()
        let day: TimeInterval = 86_400
        // 평소 하루 20장쯤 하다가 5일 쉬었다: 밀린 복습 100장
        for i in 0..<100 {
            var card = Card(id: UUID(), docID: doc, page: 0, kind: .cloze, prompt: "문장 \(i)", answer: "답\(i)")
            card.srs = SRSState(phase: .review, due: now.addingTimeInterval(-Double(i % 4 + 1) * day),
                                stability: Double(i % 10 + 1), difficulty: 5, reps: 3,
                                lastReview: now.addingTimeInterval(-Double(i % 10 + 6) * day))
            store.addCard(card)
        }
        let sample = try #require(store.cards.first)
        for d in 6...12 {
            for _ in 0..<20 {
                store.logReview(sample, rating: .good, seconds: 2, kind: .review,
                                at: now.addingTimeInterval(-Double(d) * day))
            }
        }
        #expect(store.dueCards().count == 100)

        store.updateComeback(now: now)
        let plan = try #require(settings.comeback)
        #expect(plan.daysAway == 6)
        #expect(plan.backlog == 100)
        let share = try #require(store.comebackShare(now: now))
        #expect(share == Int((100.0 / Double(plan.days())).rounded(.up)))
        let picked = store.dueCards(now: now)
        #expect(picked.count == share)
        // 떠올릴 확률이 낮은 카드부터
        let rs = picked.compactMap { $0.retrievability(now: now) }
        #expect(rs == rs.sorted())

        store.endComeback()
        #expect(settings.comeback == nil)
        #expect(store.dueCards(now: now).count == 100)
    }
}
