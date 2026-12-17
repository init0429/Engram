#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
@testable import EngramCore

/// 늘 같은 순서로 나오는 난수 (섞는 순서를 테스트에서 고정한다)
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 테스트 기준 시각: 2026-03-02 09:00 UTC
let t0 = Date(timeIntervalSince1970: 1_772_442_000)

let day: TimeInterval = 86_400

func makeCard(doc: UUID = UUID(), page: Int = 0, phase: SRSPhase = .review, due: Date = t0,
              created: Date = t0, rect: CGRect? = nil, suspended: Bool = false, kind: CardKind = .cloze,
              answer: String = "답") -> Card {
    var c = Card(id: UUID(), docID: doc, page: page, kind: kind, mark: .key,
                 prompt: "문맥 속 \(answer) 문장", answer: answer, rect: rect, createdAt: created)
    c.srs.phase = phase
    c.srs.due = due
    if phase != .new {
        c.srs.stability = 5
        c.srs.difficulty = 5
        c.srs.reps = 1
        c.srs.lastReview = due.addingTimeInterval(-5 * day)
    }
    c.suspended = suspended ? true : nil
    return c
}

/// 칸이 정해진 UTC 달력 (테스트가 기기 시간대에 따라 달라지지 않게)
var utcCalendar: Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal
}
