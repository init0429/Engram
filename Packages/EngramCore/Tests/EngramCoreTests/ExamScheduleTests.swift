import Foundation
import Testing
@testable import EngramCore

@Suite("시험에 맞춘 일정")
struct ExamScheduleTests {
    let cal = Calendar.current
    /// 오늘 오전 10시와 30일 뒤 시험
    var morning: Date { cal.date(byAdding: .hour, value: 10, to: cal.startOfDay(for: t0))! }
    var exam: Date { cal.date(byAdding: .day, value: 30, to: cal.startOfDay(for: t0))! }

    func daysBefore(_ date: Date) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: exam)).day!
    }

    @Test("시험 전 복습 날은 카드마다 시험 1~3일 전 중 하루로 정해져 있다")
    func target() {
        var leads = Set<Int>()
        for _ in 0..<60 {
            let id = UUID()
            let t = ExamSchedule.target(card: id, exam: exam)
            #expect(t == ExamSchedule.target(card: id, exam: exam))
            #expect((1...3).contains(daysBefore(t)))
            leads.insert(daysBefore(t))
        }
        #expect(leads == [1, 2, 3])
    }

    @Test("다음 복습이 시험을 넘어가면 시험 전 복습 날로 당기고, 시험 전 복습 뒤나 시험 뒤에는 그대로")
    func cap() {
        let id = UUID()
        let lead = daysBefore(ExamSchedule.target(card: id, exam: exam))
        #expect(ExamSchedule.capInterval(days: 45, card: id, now: morning, exam: exam) == 30 - lead)
        #expect(ExamSchedule.capInterval(days: 5, card: id, now: morning, exam: exam) == 5)
        #expect(ExamSchedule.capInterval(days: 45, card: id, now: morning, exam: nil) == 45)
        let inWindow = cal.date(byAdding: .day, value: 30 - lead, to: morning)!
        #expect(ExamSchedule.capInterval(days: 12, card: id, now: inWindow, exam: exam) == 12)
        let after = cal.date(byAdding: .day, value: 31, to: morning)!
        #expect(ExamSchedule.capInterval(days: 12, card: id, now: after, exam: exam) == 12)
    }

    @Test("시험 뒤로 잡힌 카드는 시험 전 복습 날에 복습할 카드가 된다")
    func pullsDue() {
        var card = makeCard(due: cal.date(byAdding: .day, value: 50, to: morning)!)
        card.srs.lastReview = morning
        let t = ExamSchedule.target(card: card.id, exam: exam)
        #expect(ExamSchedule.effectiveDue(card, exam: exam, now: morning) == t)
        #expect(ExamSchedule.effectiveDue(card, exam: nil, now: morning) == card.srs.due)
        // 시험 전 복습 날 뒤에 이미 봤으면 그대로
        card.srs.lastReview = t.addingTimeInterval(3600)
        #expect(ExamSchedule.effectiveDue(card, exam: exam, now: t.addingTimeInterval(7200)) == card.srs.due)
        // 새 카드는 당기지 않는다
        let fresh = makeCard(phase: .new, due: card.srs.due)
        #expect(ExamSchedule.effectiveDue(fresh, exam: exam, now: morning) == fresh.srs.due)
        // 고를 때도 당긴다
        var due = card
        due.srs.lastReview = morning
        let selected = DueCards.select(from: [due], now: t.addingTimeInterval(36_000), docIDs: nil, practiceIDs: [],
                                       newSlotsLeft: nil, exam: { _ in exam })
        #expect(selected.count == 1)
    }

    @Test("시험이 있는 폴더의 모든 카드가 시험 1~3일 전에 한 번은 나온다")
    func everyCardBeforeExam() {
        var rng = SeededRandom(seed: 30)
        var cards: [Card] = (0..<200).map { _ in
            var c = makeCard()
            c.srs.stability = Double.random(in: 1...120, using: &rng)
            c.srs.difficulty = Double.random(in: 2...9, using: &rng)
            c.srs.reps = 4
            c.srs.lastReview = cal.date(byAdding: .day, value: -Int.random(in: 1...20, using: &rng), to: morning)
            c.srs.due = cal.date(byAdding: .day, value: Int.random(in: 0...90, using: &rng), to: morning)!
            return c
        }
        var lastBefore: [UUID: Date] = [:]
        for d in 0..<40 {
            let now = cal.date(byAdding: .day, value: d, to: morning)!
            let due = DueCards.select(from: cards, now: now, docIDs: nil, practiceIDs: [], newSlotsLeft: nil,
                                      exam: { _ in exam })
            let ids = Set(due.map(\.id))
            for i in cards.indices where ids.contains(cards[i].id) {
                let rating: Rating = Double.random(in: 0..<1, using: &rng) < 0.9 ? .good : .again
                cards[i].srs = Scheduler.schedule(cards[i], rating, now: now, retention: 0.9, exam: exam)
                // 다시 익히는 단계(10분)는 그날 바로 끝낸다고 친다
                if cards[i].srs.phase == .relearning {
                    cards[i].srs = Scheduler.schedule(cards[i], .good, now: now.addingTimeInterval(600),
                                                      retention: 0.9, exam: exam)
                }
                if now < cal.startOfDay(for: exam) { lastBefore[cards[i].id] = now }
            }
        }
        for c in cards {
            let last = lastBefore[c.id]
            #expect(last != nil)
            if let last { #expect((1...3).contains(daysBefore(last)), "시험 \(daysBefore(last))일 전") }
        }
    }
}
