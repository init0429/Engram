import Foundation

/// 복습 기록을 파일에 적는 모양 (저장 형식 3부터).
///
/// 기록은 한 장 풀 때마다 늘어나서 몇 년 쓰면 수십만 건이 된다. 예전에는 기록 하나를
/// `{"c": 카드, "d": 문서, "t": 시각, ...}` 로 적어서 한 건에 150바이트쯤 들었고, 그래서 15,000건이 넘으면
/// 오래된 것부터 지웠다. 하지만 내 기록으로 FSRS 를 맞추려면 카드마다 처음부터의 기록이 있어야 한다.
///
/// 그래서 카드별로 묶고, 기록 하나는 숫자 배열 `[시각(ms), 평가, 걸린 시간(0.1초), 종류, 확신도, 오답 이유]` 로 적는다.
/// 뒤쪽 값이 기본값이면 생략한다. 한 건에 25바이트쯤이라 기록을 지우지 않아도 된다.
/// 읽을 때 모르는 뒤쪽 값은 건너뛰므로, 값을 뒤에 더해도 예전 앱이 그대로 읽는다 (오답 이유는 v0.11 에 더했다).
public struct ReviewHistory: Codable, Equatable, Sendable {
    public struct CardEntry: Codable, Equatable, Sendable {
        public var cardID: UUID
        public var docID: UUID
        public var events: [Packed]

        enum CodingKeys: String, CodingKey { case cardID = "c", docID = "d", events = "e" }
    }

    /// 기록 하나. 걸린 시간은 0.1초 단위로 반올림한다.
    public struct Packed: Codable, Equatable, Sendable {
        public var millis: Int64
        public var rating: Int
        public var tenths: Int
        public var kind: Int
        public var confidence: Int?
        public var mistake: Int?

        public init(_ e: ReviewEvent) {
            millis = ReviewHistory.millis(e.date)
            rating = e.rating
            tenths = Int((max(0, e.seconds) * 10).rounded())
            kind = e.effectiveKind.rawValue
            confidence = e.confidence?.rawValue
            mistake = e.mistake?.rawValue
        }

        public func event(cardID: UUID, docID: UUID) -> ReviewEvent {
            let k = ReviewKind(rawValue: kind) ?? .review
            return ReviewEvent(cardID: cardID, docID: docID,
                               date: Date(timeIntervalSince1970: Double(millis) / 1000),
                               rating: rating, seconds: Double(tenths) / 10, kind: k,
                               confidence: confidence.flatMap(Confidence.init(rawValue:)),
                               mistake: mistake.flatMap(MistakeReason.init(rawValue:)))
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            millis = try c.decode(Int64.self)
            rating = try c.decode(Int.self)
            tenths = c.isAtEnd ? 0 : try c.decode(Int.self)
            kind = c.isAtEnd ? 0 : try c.decode(Int.self)
            confidence = c.isAtEnd ? nil : try c.decodeNil() ? nil : try c.decode(Int.self)
            mistake = c.isAtEnd ? nil : try c.decodeNil() ? nil : try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(millis)
            try c.encode(rating)
            // 뒤에서부터 기본값이면 생략
            if let mistake {
                try c.encode(tenths); try c.encode(kind)
                if let confidence { try c.encode(confidence) } else { try c.encodeNil() }
                try c.encode(mistake)
            } else if let confidence {
                try c.encode(tenths); try c.encode(kind); try c.encode(confidence)
            } else if kind != 0 {
                try c.encode(tenths); try c.encode(kind)
            } else if tenths != 0 {
                try c.encode(tenths)
            }
        }
    }

    public var cards: [CardEntry]

    public init(cards: [CardEntry] = []) { self.cards = cards }

    /// 시간순 기록을 카드별로 묶는다. 카드 순서는 처음 나온 순서, 카드 안에서는 시간순.
    public init(events: [ReviewEvent]) {
        var index: [UUID: Int] = [:]
        var out: [CardEntry] = []
        for e in events {
            if let i = index[e.cardID] {
                out[i].events.append(Packed(e))
            } else {
                index[e.cardID] = out.count
                out.append(CardEntry(cardID: e.cardID, docID: e.docID, events: [Packed(e)]))
            }
        }
        for i in out.indices { out[i].events.sort { $0.millis < $1.millis } }
        cards = out
    }

    /// 다시 시간순 기록으로 푼다. 같은 시각이면 카드가 처음 나온 순서를 따른다.
    public var events: [ReviewEvent] {
        var all: [(order: Int, event: ReviewEvent)] = []
        all.reserveCapacity(cards.reduce(0) { $0 + $1.events.count })
        for (i, entry) in cards.enumerated() {
            for p in entry.events {
                all.append((i, p.event(cardID: entry.cardID, docID: entry.docID)))
            }
        }
        all.sort { $0.event.date != $1.event.date ? $0.event.date < $1.event.date : $0.order < $1.order }
        return all.map(\.event)
    }

    /// 동기화에서 같은 기록인지 가리는 것과 같은 반올림
    public static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}
