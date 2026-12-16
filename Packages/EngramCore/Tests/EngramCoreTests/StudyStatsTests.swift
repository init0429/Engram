import Foundation
import Testing
@testable import EngramCore

@Suite("나를 아는 통계")
struct StudyStatsTests {
    let doc = UUID()

    func event(_ card: Card, _ date: Date, _ rating: Rating, kind: ReviewKind = .review,
               confidence: Confidence? = nil) -> ReviewEvent {
        ReviewEvent(cardID: card.id, docID: card.docID, date: date, rating: rating.rawValue, seconds: 5,
                    kind: kind, confidence: confidence)
    }

    func reviewed(_ reps: Int) -> Card {
        var c = makeCard(doc: doc)
        c.srs.reps = reps
        return c
    }

    @Test("Wilson 구간: 100번 중 90번이면 약 82.6%~94.5%")
    func wilsonInterval() throws {
        let r = try #require(StudyStats.wilson(90, of: 100))
        #expect(abs(r.lowerBound - 0.8256) < 0.001)
        #expect(abs(r.upperBound - 0.9447) < 0.001)
        #expect(StudyStats.wilson(0, of: 0) == nil)
        // 다 맞혀도 위쪽은 1 을 넘지 않는다
        #expect(try #require(StudyStats.wilson(10, of: 10)).upperBound <= 1)
    }

    @Test("안정도만큼 지나서 본 복습은 90% 로 예측하고, 같은 날 다시 본 것은 세지 않는다")
    func retentionKnownValue() {
        // 첫 평가 '알맞음'의 안정도를 딱 3일로 두면, 3일 뒤 떠올릴 확률은 정의상 90%
        var w = FSRS.defaultParameters
        w[2] = 3
        let a = reviewed(3)
        let b = reviewed(2)
        let log = [
            event(a, t0, .good),
            event(a, t0 + 3 * day, .good),
            event(a, t0 + 10 * day, .again),
            event(b, t0, .good),
            event(b, t0 + 600, .good),  // 같은 날: 단기 기억이라 오차·통계에서 뺀다
        ]
        let r = StudyStats.retention(cards: [a, b], log: log, parameters: w)
        #expect(r.reviews == 2)
        #expect(r.recalled == 1)
        #expect(r.actual == 0.5)

        let x = reviewed(2)
        let first = StudyStats.retention(cards: [x], log: [event(x, t0, .good), event(x, t0 + 3 * day, .good)],
                                         parameters: w)
        #expect(first.reviews == 1)
        #expect(abs((first.predicted ?? 0) - 0.9) < 1e-9)

        // 기간을 정하면 그 뒤 복습만 센다 (기억 상태는 앞 기록부터 풀어서)
        let recent = StudyStats.retention(cards: [a, b], log: log, parameters: w, since: t0 + 5 * day)
        #expect(recent.reviews == 1)
        #expect(recent.recalled == 0)
        let full = FSRSOptimizer.predictedRecall(FSRSOptimizer.reviews(Array(log.prefix(3))), parameters: w)
        #expect(recent.predictedSum == full[1])
    }

    @Test("기록이 잘린 카드나 처음 본 카드는 통계에 넣지 않는다")
    func retentionSkipsUnknownHistory() {
        let a = reviewed(5)  // 다섯 번 봤다는데 기록은 둘뿐
        let log = [event(a, t0, .good), event(a, t0 + 3 * day, .good)]
        #expect(StudyStats.retention(cards: [a], log: log, parameters: FSRS.defaultParameters).reviews == 0)
    }

    @Test("기대값과 견주기: 3%p 안이나 흔들리는 범위 안이면 비슷하다")
    func compareWithExpected() {
        #expect(StudyStats.compare(.init(reviews: 20, recalled: 10), to: 0.9) == nil)
        #expect(StudyStats.compare(.init(reviews: 1000, recalled: 880), to: 0.9) == .close)
        // 100번 중 85번: 차이는 5%p 지만 구간이 90% 를 품는다
        #expect(StudyStats.compare(.init(reviews: 100, recalled: 85), to: 0.9) == .close)
        #expect(StudyStats.compare(.init(reviews: 1000, recalled: 850), to: 0.9) == .lower)
        #expect(StudyStats.compare(.init(reviews: 1000, recalled: 960), to: 0.9) == .higher)
    }

    @Test("확신도별로 맞힌 비율과 감마")
    func calibration() throws {
        let c = reviewed(1)
        var log: [ReviewEvent] = []
        for i in 0..<10 { log.append(event(c, t0 + Double(i), i < 8 ? .good : .again, confidence: .sure)) }
        for i in 0..<10 { log.append(event(c, t0 + Double(i), i < 2 ? .good : .again, confidence: .unsure)) }
        log.append(event(c, t0, .good))  // 확신도를 안 고른 것은 빼고
        log.append(event(c, t0, .hard, kind: .cram, confidence: .maybe))  // 몰아보기도 넣는다

        let cal = StudyStats.calibration(log: log)
        #expect(cal.total == 21)
        #expect(cal.row(.sure).rate == 0.8)
        #expect(cal.row(.maybe).rate == 1)
        #expect(cal.row(.unsure).rate == 0.2)
        #expect(cal.confidentMisses == 2)
        // 확실·모름 짝: 순서대로 8×8 + (확실·아마도 0) + (아마도 맞음 1 × 모름 틀림 8),
        // 어긋남 2×2 (확실 틀림 × 모름 맞음) + (확실 틀림 2 × 아마도 맞음 1)
        let gamma = try #require(cal.gamma)
        #expect(abs(gamma - (72.0 - 6.0) / 78.0) < 1e-12)

        // 늘 맞히면 확신도가 가릴 것이 없다
        let easy = StudyStats.calibration(log: [event(c, t0, .good, confidence: .sure),
                                                event(c, t0, .good, confidence: .unsure)])
        #expect(easy.gamma == nil)
        // 기간
        #expect(StudyStats.calibration(log: log, since: t0 + 5).total == 10)
    }

    @Test("다음 복습 예상: 다음 날부터 처음 본 결과로 맞춰 보고, 다 보거나 2주가 지나면 정해진다")
    func predictionOutcome() throws {
        let cal = utcCalendar
        let a = reviewed(2), b = reviewed(1), c = reviewed(0)
        let p = RecallPrediction(docID: doc, date: t0 + 3600, cardIDs: [a.id, b.id, c.id], predicted: 0.9)
        let log = [
            event(a, t0 + 2 * 3600, .good, kind: .cover),  // 같은 날 가리기: 세지 않는다
            event(a, t0 + day, .good),
            event(a, t0 + 3 * day, .again),  // 처음 것만 센다
            event(b, t0 + 2 * day, .again, kind: .pretest),  // 먼저 떠올리기는 결과가 아니다
            event(b, t0 + 3 * day, .again, kind: .cram),
        ]
        let early = try #require(StudyStats.outcomes([p], log: log, now: t0 + 5 * day, calendar: cal).first)
        #expect(early.checked == 2)
        #expect(early.recalled == 1)
        #expect(early.actual == 0.5)
        #expect(!early.settled)
        #expect(StudyStats.predictionBias([early]) == nil)

        let late = try #require(StudyStats.outcomes([p], log: log, now: t0 + 15 * day, calendar: cal).first)
        #expect(late.settled)
        #expect(abs((late.gap ?? 0) - 0.4) < 1e-12)

        let all = log + [event(c, t0 + 4 * day, .good)]
        let done = try #require(StudyStats.outcomes([p], log: all, now: t0 + 5 * day, calendar: cal).first)
        #expect(done.settled)
        #expect(done.checked == 3)
        // 두 예상의 평균: 0.9 − 2/3 과 0.5 − 1
        let other = RecallPrediction(docID: doc, date: t0, cardIDs: [a.id], predicted: 0.5)
        let both = StudyStats.outcomes([p, other], log: all, now: t0 + 5 * day, calendar: cal)
        let bias = try #require(StudyStats.predictionBias(both))
        #expect(abs(bias - ((0.9 - 2.0 / 3.0) + (0.5 - 1)) / 2) < 1e-12)
    }

    @Test("새 카드를 세 장 넘게 만들었고 오늘 이 문서에서 묻지 않았을 때만 묻는다")
    func whenToAsk() {
        let cal = utcCalendar
        #expect(!StudyStats.shouldAskPrediction(newCards: 2, lastAsked: nil, now: t0, calendar: cal))
        #expect(StudyStats.shouldAskPrediction(newCards: 3, lastAsked: nil, now: t0, calendar: cal))
        #expect(!StudyStats.shouldAskPrediction(newCards: 5, lastAsked: t0 - 3600, now: t0, calendar: cal))
        #expect(StudyStats.shouldAskPrediction(newCards: 5, lastAsked: t0 - day, now: t0, calendar: cal))
        // 예상 비율은 0…1 로 묶는다
        #expect(RecallPrediction(docID: doc, date: t0, cardIDs: [], predicted: 1.4).predicted == 1)
    }

    @Test("예상은 저장했다 읽어도 같고, 두 기기의 것을 합치며, 지운 문서 것은 버린다")
    func predictionsPersistAndMerge() throws {
        let docRecord = DocumentRecord(id: doc, title: "생물", path: "/x.pdf", pageCount: 3)
        let mine = RecallPrediction(docID: doc, date: t0, cardIDs: [UUID()], predicted: 0.7)
        let theirs = RecallPrediction(docID: doc, date: t0 + day, cardIDs: [UUID()], predicted: 0.4)
        let gone = RecallPrediction(docID: UUID(), date: t0, cardIDs: [], predicted: 0.4)
        let snap = LibrarySnapshot(documents: [docRecord], predictions: [mine])
        let decoded = try JSONDecoder().decode(LibrarySnapshot.self, from: JSONEncoder().encode(snap))
        #expect(decoded.predictions == [mine])

        var ledger = SyncLedger(deviceID: "mac")
        ledger.observe(snap, now: t0)
        let remote = LibrarySnapshot(documents: [docRecord], predictions: [theirs, gone, mine])
        let file = DeviceFile(deviceID: "ipad", deviceName: "iPad", savedAt: t0, library: remote,
                              stamps: [:], tombstones: [:], own: DayCounters())
        let merged = SyncMerge.merge(local: snap, ledger: ledger, remotes: [file]).library
        #expect(merged.predictions == [mine, theirs])
    }
}
