import Foundation
import Testing
@testable import EngramCore

@Suite("복습 일정")
struct SchedulerTests {
    @Test("기억 안정도만큼 지나면 떠올릴 확률은 목표 기억률(90%)")
    func retrievabilityAtStability() {
        let r = Scheduler.retrievability(elapsedDays: 10, stability: 10)
        #expect(abs(r - 0.9) < 1e-9)
        #expect(Scheduler.retrievability(elapsedDays: 0, stability: 10) == 1)
        #expect(Scheduler.retrievability(elapsedDays: 5, stability: 0) == 0)
    }

    @Test("시간이 지날수록 떠올릴 확률은 줄어든다")
    func retrievabilityDecreases() {
        let values = [0.0, 1, 5, 20, 100].map { Scheduler.retrievability(elapsedDays: $0, stability: 8) }
        for (a, b) in zip(values, values.dropFirst()) {
            #expect(a > b)
        }
    }

    @Test("새 카드를 처음 풀면 오늘 안에 다시 나온다 (쉬움은 바로 며칠 뒤)")
    func firstReviewOfNewCard() {
        for rating in [Rating.again, .hard, .good] {
            let s = Scheduler.schedule(SRSState(), rating, now: t0, retention: 0.9)
            #expect(s.phase == .learning)
            #expect(s.due > t0 && s.due <= t0.addingTimeInterval(day))
            #expect(s.reps == 1)
            #expect(s.lastReview == t0)
            #expect(s.stability > 0)
            #expect((1...10).contains(s.difficulty))
        }
        let easy = Scheduler.schedule(SRSState(), .easy, now: t0, retention: 0.9)
        #expect(easy.phase == .review)
        #expect(easy.due >= t0.addingTimeInterval(day))
    }

    @Test("평가가 좋을수록 첫 기억 안정도가 크고 난이도는 낮다")
    func initialStateOrdering() {
        let states = Rating.allCases.map { Scheduler.schedule(SRSState(), $0, now: t0, retention: 0.9) }
        for (a, b) in zip(states, states.dropFirst()) {
            #expect(a.stability < b.stability)
            #expect(a.difficulty >= b.difficulty)
        }
    }

    @Test("익히는 중에 '보통'을 고르면 복습 단계로 넘어간다")
    func graduatesFromLearning() {
        var s = Scheduler.schedule(SRSState(), .good, now: t0, retention: 0.9)
        var now = s.due
        for _ in 0..<3 where s.phase == .learning {
            s = Scheduler.schedule(s, .good, now: now, retention: 0.9)
            now = s.due
        }
        #expect(s.phase == .review)
        #expect(s.due.timeIntervalSince(s.lastReview!) >= day)
    }

    @Test("복습 카드를 잊으면 다시 익히는 중으로, 잊은 횟수가 늘고 안정도는 줄어든다")
    func lapse() {
        let reviewState = makeCard(due: t0).srs
        let s = Scheduler.schedule(reviewState, .again, now: t0, retention: 0.9)
        #expect(s.phase == .relearning)
        #expect(s.lapses == reviewState.lapses + 1)
        #expect(s.stability < reviewState.stability)
        #expect(s.due < t0.addingTimeInterval(day))
    }

    @Test("제때 맞히면 간격이 늘어나고, 쉬움일수록 더 늘어난다")
    func successfulReviewGrowsInterval() {
        let reviewState = makeCard(due: t0).srs
        let hard = Scheduler.schedule(reviewState, .hard, now: t0, retention: 0.9)
        let good = Scheduler.schedule(reviewState, .good, now: t0, retention: 0.9)
        let easy = Scheduler.schedule(reviewState, .easy, now: t0, retention: 0.9)
        #expect(good.stability > reviewState.stability)
        #expect(hard.due <= good.due)
        #expect(good.due < easy.due)
        #expect(good.phase == .review)
        #expect(good.lapses == reviewState.lapses)
    }

    @Test("목표 기억률을 높이면 간격이 짧아진다")
    func retentionShortensInterval() {
        let s = 20.0
        let i80 = Scheduler.intervalDays(for: s, retention: 0.80)
        let i90 = Scheduler.intervalDays(for: s, retention: 0.90)
        let i95 = Scheduler.intervalDays(for: s, retention: 0.95)
        #expect(i80 > i90)
        #expect(i90 > i95)
        #expect(abs(i90 - s) <= 1)
    }

    @Test("간격은 하루 이상, 100년 이하")
    func intervalBounds() {
        #expect(Scheduler.intervalDays(for: 0.01) == 1)
        #expect(Scheduler.intervalDays(for: 1_000_000) == 36_500)
    }

    @Test("남은 시간 문구")
    func labels() {
        #expect(Scheduler.label(from: t0, to: t0.addingTimeInterval(30)) == "1분 안")
        #expect(Scheduler.label(from: t0, to: t0.addingTimeInterval(10 * 60)) == "10분")
        #expect(Scheduler.label(from: t0, to: t0.addingTimeInterval(3 * 3600)) == "3시간")
        #expect(Scheduler.label(from: t0, to: t0.addingTimeInterval(4 * day)) == "4일")
        #expect(Scheduler.label(from: t0, to: t0.addingTimeInterval(90 * day)) == "3개월")
        #expect(Scheduler.label(from: t0, to: t0.addingTimeInterval(730 * day)) == "2.0년")
        #expect(Scheduler.dueLabel(makeCard(phase: .new), now: t0) == "새 카드")
        #expect(Scheduler.dueLabel(makeCard(due: t0), now: t0) == "지금")
    }

    @Test("카드의 지금 떠올릴 확률")
    func cardRetrievability() {
        var card = makeCard(due: t0)
        card.srs.lastReview = t0
        card.srs.stability = 3
        #expect(card.retrievability(now: t0) == 1)
        #expect(abs((card.retrievability(now: t0.addingTimeInterval(3 * day)) ?? 0) - 0.9) < 1e-9)
        #expect(makeCard(phase: .new).retrievability(now: t0) == nil)
    }
}

@Suite("모델")
struct ModelTests {
    @Test("PDF 주석 태그는 쓰고 다시 읽어도 같다")
    func tagRoundTrip() {
        let tag = EngramTag(kind: .highlight, mark: .definition, id: UUID())
        #expect(EngramTag(tag.string) == tag)
        #expect(EngramTag(EngramTag(kind: .occlusion, mark: nil, id: tag.id).string)?.mark == nil)
        #expect(EngramTag("engram|zz|key|\(UUID().uuidString)") == nil)
        #expect(EngramTag("다른 앱 메모") == nil)
        #expect(EngramTag(nil) == nil)
    }

    @Test("빈칸 카드의 문맥 문장 찾기")
    func clozeSentence() {
        let page = "세포는 생명의 기본 단위이다. 미토콘드리아는 세포의 발전소라고 불린다. 끝."
        #expect(TextContext.sentence(containing: "미토콘드리아", in: page) == "미토콘드리아는 세포의 발전소라고 불린다.")
        // 칠한 말이 문장 전체와 거의 같으면 빈칸 카드가 될 수 없다
        #expect(TextContext.sentence(containing: "끝", in: page) == nil)
    }

    @Test("빈칸 앞면은 답을 가린다")
    func clozeFront() {
        var c = makeCard(answer: "발전소")
        c.prompt = "미토콘드리아는 세포의 발전소라고 불린다."
        let front = TextContext.clozeFront(c)
        #expect(!front.contains("발전소"))
        #expect(front.hasPrefix("미토콘드리아는 세포의 ［"))
    }

    @Test("예전 저장 파일(없는 항목)도 읽힌다")
    func decodesOldCard() throws {
        let json = """
        {"id":"\(UUID().uuidString)","docID":"\(UUID().uuidString)","page":3,"kind":"cloze","prompt":"p","answer":"a",
         "createdAt":0,"srs":{"phase":"new","due":0,"stability":0,"difficulty":0,"reps":0,"lapses":0}}
        """
        let card = try JSONDecoder().decode(Card.self, from: Data(json.utf8))
        #expect(card.page == 3)
        #expect(card.mark == nil)
        #expect(!card.isSuspended)
        #expect(card.note == nil)
    }
}
