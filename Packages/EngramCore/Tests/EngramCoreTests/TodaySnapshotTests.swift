import Foundation
import Testing
@testable import EngramCore

@Suite("오늘 할 일 (iPhone·위젯)")
struct TodaySnapshotTests {
    let cal = utcCalendar

    private func folder(_ name: String, exam: Date?) -> Folder {
        Folder(id: UUID(), name: name, colorIndex: 0, examDate: exam, createdAt: t0)
    }

    @Test("지금 풀 카드, 새 카드, 시간, 가까운 시험")
    func make() {
        let due = [makeCard(), makeCard(), makeCard(phase: .new)]
        let later = [makeCard(due: t0.addingTimeInterval(3600)), makeCard(due: t0.addingTimeInterval(2 * 3600)),
                     makeCard(due: t0.addingTimeInterval(10 * day))]
        let folders = [folder("기말", exam: t0.addingTimeInterval(12 * day)),
                       folder("중간", exam: t0.addingTimeInterval(-3 * day)),
                       folder("모의고사", exam: t0.addingTimeInterval(5 * day)),
                       folder("메모", exam: nil)]
        let s = TodaySnapshot.make(due: due, later: later, secondsPerCard: 20, reviewedToday: 4, folders: folders,
                                   mistakes: 2, now: t0, calendar: cal)
        #expect(s.due == 3)
        #expect(s.newCards == 1)
        #expect(s.minutes == 1)   // 3장 × 20초 = 1분
        #expect(s.upcoming.count == 2)   // 3일 넘게 남은 카드는 적지 않는다
        #expect(s.exams.map(\.name) == ["모의고사", "기말"])   // 지난 시험은 빼고 가까운 순
        #expect(s.exam?.label(now: t0, calendar: cal) == "모의고사 D-5")
        #expect(s.headline == "복습 3장")
        #expect(s.detail(now: t0) == "약 1분 · 새 카드 1장")
    }

    @Test("10분 동안 풀 카드 수")
    func cardsForMinutes() {
        var s = TodaySnapshot(made: t0, due: 100, newCards: 0, reviewedToday: 0, upcoming: [], exams: [],
                              mistakes: 0, secondsPerCard: 15)
        #expect(s.cards(forMinutes: 10) == 40)
        s.due = 12
        #expect(s.cards(forMinutes: 10) == 12)
        s.due = 0
        #expect(s.cards(forMinutes: 10) == 0)
        s = TodaySnapshot(made: t0, due: 5, newCards: 0, reviewedToday: 0, upcoming: [], exams: [],
                          mistakes: 0, secondsPerCard: 9_000)
        #expect(s.cards(forMinutes: 10) == 1)
    }

    @Test("앱을 열지 않아도 때가 된 카드를 센다")
    func projection() {
        let s = TodaySnapshot(made: t0, due: 0, newCards: 0, reviewedToday: 7,
                              upcoming: [t0.addingTimeInterval(3600), t0.addingTimeInterval(7200), t0.addingTimeInterval(day)],
                              exams: [.init(name: "기말", date: t0.addingTimeInterval(day))],
                              mistakes: 0, secondsPerCard: 12)
        #expect(s.headline == "오늘 복습 끝")
        #expect(s.detail(now: t0) == "다음 복습 \(Scheduler.label(from: t0, to: t0.addingTimeInterval(3600))) 뒤")

        let later = s.at(t0.addingTimeInterval(2 * 3600), calendar: cal)
        #expect(later.due == 2)
        #expect(later.upcoming.count == 1)
        #expect(later.reviewedToday == 7)

        let tomorrow = s.at(t0.addingTimeInterval(day + 60), calendar: cal)
        #expect(tomorrow.due == 3)
        #expect(tomorrow.reviewedToday == 0)
        #expect(tomorrow.exam?.label(now: t0.addingTimeInterval(day + 60), calendar: cal) == "기말 D-DAY")
        #expect(s.at(t0.addingTimeInterval(2 * day), calendar: cal).exams.isEmpty)
        #expect(s.isStale(now: t0.addingTimeInterval(day), calendar: cal))
        #expect(!s.isStale(now: t0.addingTimeInterval(3600), calendar: cal))
        // 과거로는 바꾸지 않는다
        #expect(s.at(t0.addingTimeInterval(-60), calendar: cal) == s)
    }

    @Test("위젯 타임라인: 숫자가 바뀌는 때마다, 너무 잦지 않게")
    func timeline() {
        let s = TodaySnapshot(made: t0, due: 1, newCards: 0, reviewedToday: 0,
                              upcoming: [t0.addingTimeInterval(60), t0.addingTimeInterval(3600)],
                              exams: [], mistakes: 0, secondsPerCard: 12)
        let dates = s.timeline(from: t0, count: 4, calendar: cal)
        #expect(dates.count == 4)
        #expect(dates[0] == t0)
        #expect(dates[1] == t0.addingTimeInterval(15 * 60))   // 1분 뒤 카드는 15분 간격에 묶는다
        #expect(dates[2] == t0.addingTimeInterval(3600))
        // 그다음은 자정 (2026-03-03 00:00 UTC)
        #expect(dates[3] == cal.startOfDay(for: t0.addingTimeInterval(day)))
        #expect(zip(dates, dates.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test("파일로 적고 읽기, 같은 내용 알아보기")
    func roundTrip() throws {
        let s = TodaySnapshot(made: t0, due: 3, newCards: 1, reviewedToday: 2, upcoming: [t0.addingTimeInterval(600)],
                              exams: [.init(name: "기말", date: t0.addingTimeInterval(9 * day))],
                              mistakes: 4, secondsPerCard: 14.5)
        let data = try #require(s.encoded())
        #expect(TodaySnapshot.decode(data) == s)
        var other = s
        other.made = t0.addingTimeInterval(30)
        #expect(other.sameContent(as: s))
        other.due = 4
        #expect(!other.sameContent(as: s))
        #expect(TodaySnapshot.decode(Data("{}".utf8)) == nil)
        #if os(macOS) || os(iOS)
        // App Group 을 정하지 않았으면 적지 않는다 (App Group 은 Apple 기기에만 있다)
        #expect(TodaySnapshot.sharedURL(group: nil) == nil)
        #expect(TodaySnapshot.sharedURL(group: "") == nil)
        #expect(TodaySnapshot.sharedURL(group: "$(ENGRAM_APP_GROUP)") == nil)
        #expect(!s.save(group: ""))
        #endif
    }
}
