import EngramCore
import Foundation
import Testing
@testable import EngramLibrary

/// 임시 폴더의 저장소로만 한다 (진짜 라이브러리는 건드리지 않는다)
@Suite("오늘 할 일 (저장소)", .serialized)
struct TodayStoreTests {
    @Test("집중 모드로 고른 폴더의 카드만 센다")
    func scoped() throws {
        let settings = StudySettings.shared
        let saved = settings.comeback
        defer { settings.comeback = saved }
        settings.comeback = nil

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engram-today-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        let now = Date()
        let math = store.addFolder(name: "수학", colorIndex: 0, examDate: now.addingTimeInterval(10 * 86_400))
        let history = store.addFolder(name: "한국사", colorIndex: 1, examDate: now.addingTimeInterval(3 * 86_400))
        let a = store.addDocument(id: UUID(), title: "수학 1", path: dir.appendingPathComponent("a.pdf").path, pageCount: 1)
        let b = store.addDocument(id: UUID(), title: "한국사", path: dir.appendingPathComponent("b.pdf").path, pageCount: 1)
        store.moveDocument(a.id, to: math.id)
        store.moveDocument(b.id, to: history.id)
        func add(_ doc: UUID, dueIn: TimeInterval) {
            var card = Card(id: UUID(), docID: doc, page: 0, kind: .cloze, prompt: "문장", answer: "답")
            card.srs = SRSState(phase: .review, due: now.addingTimeInterval(dueIn), stability: 5, difficulty: 5,
                                reps: 2, lastReview: now.addingTimeInterval(-5 * 86_400))
            store.addCard(card)
        }
        for _ in 0..<3 { add(a.id, dueIn: -3600) }
        for _ in 0..<5 { add(b.id, dueIn: -3600) }
        add(a.id, dueIn: 3600)

        let all = store.todaySnapshot(now: now)
        #expect(all.due == 8)
        #expect(all.upcoming.count == 1)
        #expect(all.exam?.name == "한국사")

        let scope = store.docIDs(inFolders: [math.id])
        #expect(scope == [a.id])
        let focused = store.todaySnapshot(now: now, scope: scope)
        #expect(focused.due == 3)
        #expect(focused.upcoming.count == 1)
        #expect(focused.exams.map(\.name) == ["수학"])
        #expect(store.dueCards(scope: scope, now: now).allSatisfy { $0.docID == a.id })
    }
}
