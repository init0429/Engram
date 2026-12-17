import Foundation
import Testing
@testable import EngramCore

@Suite("사용자 테스트용 익명 통계")
struct UsageReportTests {
    static let settings = UsageReport.Settings(newPerDay: 20, askConfidence: true, typeAnswers: false,
                                               twoButtons: false, guidanceAuto: true, coaching: true,
                                               loadBalance: true, restDays: 1, fsrsAutoFit: true,
                                               assistant: "auto", reminder: false)

    /// 이름·내용이 드러나는 값을 일부러 넣은 라이브러리
    static func library() -> (LibrarySnapshot, secrets: [String]) {
        let now = t0
        let docA = UUID(), docB = UUID(), tutorial = UUID()
        var folder = Folder(id: UUID(), name: "비밀폴더이름", colorIndex: 0, examDate: now.addingTimeInterval(9 * day),
                            createdAt: now)
        folder.subject = "비밀과목"
        var a = DocumentRecord(id: docA, title: "비밀문서제목", path: "/Users/someone/비밀경로.pdf", pageCount: 10,
                               addedAt: now.addingTimeInterval(-10 * day))
        a.folderID = folder.id
        let b = DocumentRecord(id: docB, title: "두번째비밀", path: "/x/y.pdf", pageCount: 3,
                               addedAt: now.addingTimeInterval(-9 * day),
                               source: SourceInfo(kind: "docx", files: [SourceFile(path: "/비밀원본.docx")], importedAt: now))
        let t = DocumentRecord(id: tutorial, title: "튜토리얼", path: "/t.pdf", pageCount: 2, isPractice: true)
        var c1 = makeCard(doc: docA, phase: .review, due: now.addingTimeInterval(-8 * day), answer: "비밀정답")
        c1.note = "비밀메모"
        c1.createdAt = now.addingTimeInterval(-9 * day)
        var c2 = makeCard(doc: docB, phase: .new, due: now, kind: .question, answer: "또다른비밀")
        c2.createdAt = now.addingTimeInterval(-8 * day)
        var c3 = makeCard(doc: docB, phase: .review, due: now.addingTimeInterval(day), kind: .occlusion)
        c3.problem = ProblemSpec(answerKind: .short, accepted: ["비밀답"])
        c3.createdAt = now.addingTimeInterval(-8 * day)
        let practiceCard = makeCard(doc: tutorial, phase: .review, due: now)
        var log: [ReviewEvent] = []
        // 3일 연속 (5·4·3일 전), 하루 쉬고 오늘
        for (ago, rating) in [(5, Rating.good), (4, .again), (3, .good), (0, .good)] {
            log.append(ReviewEvent(cardID: c1.id, docID: docA, date: now.addingTimeInterval(-Double(ago) * day + 60),
                                   rating: rating.rawValue, seconds: 8, kind: .review,
                                   confidence: ago == 4 ? .sure : nil, mistake: ago == 4 ? .concept : nil))
        }
        log.append(ReviewEvent(cardID: c3.id, docID: docB, date: now.addingTimeInterval(-2 * day), rating: 3,
                               seconds: 4, kind: .cram))
        log.append(ReviewEvent(cardID: practiceCard.id, docID: tutorial, date: now, rating: 3, seconds: 2, kind: .review))
        let snap = LibrarySnapshot(documents: [a, b, t], cards: [c1, c2, c3, practiceCard], activity: [:],
                                   folders: [folder], reviewLog: log,
                                   studySeconds: [Self.key(now.addingTimeInterval(-day)): 600])
        let secrets = ["비밀폴더이름", "비밀과목", "비밀문서제목", "비밀경로", "두번째비밀", "비밀원본", "비밀정답", "비밀메모",
                       "또다른비밀", "비밀답", "튜토리얼", "someone", docA.uuidString, docB.uuidString, c1.id.uuidString]
        return (snap, secrets)
    }

    static func key(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = utcCalendar
        f.timeZone = utcCalendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func report() -> (UsageReport, secrets: [String]) {
        let (snap, secrets) = library()
        let profile = StudyProfile(stage: .highVocational, grade: 2, goals: [.certificate],
                                   field: nil, experience: .beginner, minutesPerDay: 40, createdAt: t0)
        let r = UsageReport.make(library: snap, profile: profile, settings: settings, retention: 0.9,
                                 parameters: FSRS.defaultParameters, personalizedFSRS: false,
                                 appVersion: "1.0.0", platform: "mac", now: t0, calendar: utcCalendar)
        return (r, secrets)
    }

    @Test("내용·이름·경로·ID 는 하나도 들어가지 않는다")
    func noPrivateText() throws {
        let (r, secrets) = Self.report()
        let text = r.text
        for s in secrets {
            #expect(!text.contains(s), "\(s) 가 들어갔어요")
        }
        // 시각은 만든 날 하나만
        #expect(!text.contains("T0") && !text.contains(":00"))
        #expect(r.created == "2026-03-02")
    }

    @Test("튜토리얼은 빼고 센다")
    func counts() {
        let (r, _) = Self.report()
        #expect(r.library.documents == 2)
        #expect(r.library.importedDocuments == 1)
        #expect(r.library.folders == 1)
        #expect(r.library.foldersWithExam == 1)
        #expect(r.library.cards == 3)
        #expect(r.library.clozeCards == 1)
        #expect(r.library.questionCards == 1)
        #expect(r.library.problemCards == 1)
        #expect(r.library.occlusionCards == 0)
        #expect(r.library.newCards == 1)
        #expect(r.library.dueNow == 1)
        #expect(r.library.overdueWeek == 1)
        #expect(r.reviews.total == 5)
        #expect(r.reviews.byKind == ["review": 4, "cram": 1])
        #expect(r.reviews.mistakes == ["concept": 1])
        #expect(r.reviews.againRate == 0.2)
        #expect(r.reviews.confidenceShare == 0.2)
        #expect(r.profile?.stage == "highVocational")
        #expect(r.profile?.goals == ["certificate"])
    }

    @Test("이탈 지점과 날마다 기록")
    func funnelAndDays() {
        let (r, _) = Self.report()
        #expect(r.funnel.hasDocument && r.funnel.hasCard && r.funnel.hasReview && r.funnel.profileDone)
        #expect(r.funnel.daysSinceStart == 10)
        #expect(r.funnel.daysToFirstCard == 1)
        #expect(r.funnel.daysToFirstReview == 5)
        #expect(r.funnel.lastActiveDaysAgo == 0)
        #expect(r.activity.reviewsPerDay.count == UsageReport.days)
        #expect(r.activity.reviewsPerDay.last == 1)
        #expect(r.activity.reviewsPerDay[UsageReport.days - 1 - 5] == 1)
        // 몰아보기는 떠올리기 날로 세지 않는다
        #expect(r.activity.reviewsPerDay[UsageReport.days - 1 - 2] == 0)
        #expect(r.activity.activeDays == 4)
        #expect(r.activity.longestRun == 3)
        #expect(r.activity.readingMinutesPerDay[UsageReport.days - 2] == 10)
    }

    @Test("빈 라이브러리도 만든다")
    func empty() {
        let r = UsageReport.make(library: LibrarySnapshot(), profile: nil, settings: Self.settings, retention: 0.9,
                                 parameters: FSRS.defaultParameters, personalizedFSRS: false, appVersion: "1.0.0",
                                 platform: "ipad", now: t0, calendar: utcCalendar)
        #expect(!r.funnel.hasDocument && !r.funnel.profileDone)
        #expect(r.funnel.daysSinceStart == nil)
        #expect(r.reviews.againRate == nil)
        #expect(r.memory.actual == nil)
        #expect(r.text.contains("\"platform\" : \"ipad\""))
    }
}
