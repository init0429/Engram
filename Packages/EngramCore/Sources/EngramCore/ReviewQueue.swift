import Foundation

/// 과목을 정하지 않은 문서의 복습 순서
public enum ReviewOrder: String, CaseIterable, Identifiable, Sendable {
    /// 섞어서 (기한 지난 카드 먼저, 새 카드는 3장마다 1장)
    case shuffled
    /// 문서 위에서부터 순서대로 (문서 → 페이지 → 위쪽 → 왼쪽)
    case document

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .shuffled: return "섞어서"
        case .document: return "문서 순서대로"
        }
    }
}

/// 복습 카드 순서 정하기
public enum ReviewQueue {
    /// 과목별로 모은 다음, 과목마다 맞는 순서로 늘어놓는다.
    /// 서로 다른 과목(수학과 국어)끼리 섞어 봐야 구별할 게 없어서 이득이 없으니, 과목 안에서만 섞는다.
    public static func build(_ cards: [Card], subject: (UUID) -> StudySubject?, order: ReviewOrder,
                             rank: [UUID: Int]) -> [Card] {
        var rng = SystemRandomNumberGenerator()
        return build(cards, subject: subject, order: order, rank: rank, using: &rng)
    }

    public static func build<G: RandomNumberGenerator>(_ cards: [Card], subject: (UUID) -> StudySubject?,
                                                       order: ReviewOrder, rank: [UUID: Int],
                                                       using rng: inout G) -> [Card] {
        var plain: [Card] = []
        var bySubject: [StudySubject: [Card]] = [:]
        for card in cards {
            if let s = subject(card.docID) {
                bySubject[s, default: []].append(card)
            } else {
                plain.append(card)
            }
        }

        // 묶음(과목 없는 문서 + 과목별)을 가장 오래 밀린 카드가 있는 것부터 낸다.
        // 늘 같은 순서면 "10분만" 복습에서 뒤쪽 과목이 계속 밀린다.
        var blocks: [(due: Date, cards: [Card])] = []
        func earliest(_ cs: [Card]) -> Date { cs.map(\.srs.due).min() ?? .distantFuture }
        // 과목을 정하지 않은 문서: 지금까지의 기본 복습
        // 섞어 내는 묶음에서는 문제 카드끼리 같은 유형이 연달아 나오지 않게 한다 (순서대로 내는 묶음은 그대로)
        if !plain.isEmpty {
            blocks.append((earliest(plain), order == .document
                ? positionSorted(plain, rank: rank)
                : Interleave.problemsSpread(mixed(plain, using: &rng), using: &rng)))
        }
        for s in StudySubject.allCases {
            guard let group = bySubject[s], !group.isEmpty else { continue }
            let ordered: [Card]
            switch s.order {
            case .interleaved: ordered = Interleave.problemsSpread(spread(mixed(group, using: &rng)), using: &rng)
            case .inOrder: ordered = positionSorted(group, rank: rank)
            case .blockedShuffled: ordered = blocked(group, rank: rank, using: &rng)
            }
            blocks.append((earliest(group), ordered))
        }
        // 같은 때면 넣은 순서(과목 없는 문서 → 과목 순서)를 지킨다
        let sorted = blocks.enumerated().sorted { a, b in
            a.element.due != b.element.due ? a.element.due < b.element.due : a.offset < b.offset
        }
        return sorted.flatMap { $0.element.cards }
    }

    /// 기본 섞기: 기한이 지난 카드 먼저 섞고, 새 카드는 복습 3장마다 1장씩
    public static func mixed(_ cards: [Card]) -> [Card] {
        var rng = SystemRandomNumberGenerator()
        return mixed(cards, using: &rng)
    }

    public static func mixed<G: RandomNumberGenerator>(_ cards: [Card], using rng: inout G) -> [Card] {
        let old = cards.filter { $0.srs.phase != .new }.shuffled(using: &rng)
        let fresh = cards.filter { $0.srs.phase == .new }.shuffled(using: &rng)
        guard !old.isEmpty, !fresh.isEmpty else { return old + fresh }
        var out: [Card] = []
        var i = 0, j = 0
        while i < old.count || j < fresh.count {
            for _ in 0..<3 where i < old.count {
                out.append(old[i])
                i += 1
            }
            if j < fresh.count {
                out.append(fresh[j])
                j += 1
            }
        }
        return out
    }

    /// 같은 문서(안 되면 같은 페이지) 카드가 연달아 나오지 않게 고르게 펼친다
    public static func spread(_ cards: [Card]) -> [Card] {
        var rest = cards
        var out: [Card] = []
        out.reserveCapacity(cards.count)
        while !rest.isEmpty {
            var pick = 0
            if let last = out.last {
                if let i = rest.firstIndex(where: { $0.docID != last.docID }) {
                    pick = i
                } else if let i = rest.firstIndex(where: { $0.page != last.page }) {
                    pick = i
                }
            }
            out.append(rest.remove(at: pick))
        }
        return out
    }

    /// 문서별로 모으고, 문서 안에서는 섞는다 (순서 자체를 외우지 않게)
    public static func blocked<G: RandomNumberGenerator>(_ cards: [Card], rank: [UUID: Int],
                                                         using rng: inout G) -> [Card] {
        let groups = Dictionary(grouping: cards, by: \.docID)
        let docs = groups.keys.sorted { (rank[$0] ?? Int.max, $0.uuidString) < (rank[$1] ?? Int.max, $1.uuidString) }
        return docs.flatMap { (groups[$0] ?? []).shuffled(using: &rng) }
    }

    /// 위에서부터: 문서(사이드바 순서) → 페이지 → 위쪽 줄 먼저 → 왼쪽 먼저
    public static func positionSorted(_ cards: [Card], rank: [UUID: Int]) -> [Card] {
        cards.sorted { a, b in
            let ra = rank[a.docID] ?? Int.max, rb = rank[b.docID] ?? Int.max
            if ra != rb { return ra < rb }
            if a.docID != b.docID { return a.docID.uuidString < b.docID.uuidString }
            if a.page != b.page { return a.page < b.page }
            // PDF 좌표는 아래쪽이 0이라 위에 있을수록 값이 크다. 6pt 단위로 같은 줄로 본다.
            let ya = Int(((a.rect?.maxY ?? 0) / 6).rounded(.down))
            let yb = Int(((b.rect?.maxY ?? 0) / 6).rounded(.down))
            if ya != yb { return ya > yb }
            let xa = a.rect?.minX ?? 0, xb = b.rect?.minX ?? 0
            if xa != xb { return xa < xb }
            return a.createdAt < b.createdAt
        }
    }

    /// 사이드바에 보이는 순서: 폴더 순서 → 폴더 안 문서 → 폴더 밖 문서
    public static func documentRank(folders: [Folder], documents: [DocumentRecord]) -> [UUID: Int] {
        let folderIDs = Set(folders.map(\.id))
        var rank: [UUID: Int] = [:]
        var n = 0
        for folder in folders {
            for doc in documents where doc.folderID == folder.id && rank[doc.id] == nil {
                rank[doc.id] = n
                n += 1
            }
        }
        // 폴더 밖 문서, 그리고 지워진 폴더를 가리키는 문서
        for doc in documents where rank[doc.id] == nil && !(doc.folderID.map(folderIDs.contains) ?? false) {
            rank[doc.id] = n
            n += 1
        }
        return rank
    }
}

/// 평가한 카드를 이번 세션에서 다시 낼지
public enum SessionRequeue {
    public struct Decision: Equatable, Sendable {
        /// 몇 장 뒤에 다시 낼지
        public var after: Int
        /// 몰아보기에서 앞으로 몇 번 더 맞혀야 끝나는지
        public var needCorrect: Int?

        public init(after: Int, needCorrect: Int? = nil) {
            self.after = after
            self.needCorrect = needCorrect
        }
    }

    /// - 몰아보기(일정 없음): 틀리면 두 번 맞혀야 끝난다.
    /// - 복습: 몇 분 뒤 다시 익히는 카드는 4장 뒤에 다시 낸다. 확신했는데 틀린 카드는 일정과 상관없이 2장 뒤에
    ///   한 번 더 묻는다 — 확신했던 오답은 피드백으로 잘 고쳐지지만 다시 묻지 않으면 되돌아오기도 한다
    ///   (Butterfield & Metcalfe 2001, Metcalfe 외 2011).
    public static func decide(rating: Rating, confidence: Confidence?, cram: Bool, needCorrect: Int?,
                              dueSoon: Bool) -> Decision? {
        if cram {
            if rating == .again { return Decision(after: 3, needCorrect: 2) }
            if let n = needCorrect, n > 1 { return Decision(after: 5, needCorrect: n - 1) }
            return nil
        }
        if confidence == .sure, rating == .again { return Decision(after: 2) }
        return dueSoon ? Decision(after: 4) : nil
    }
}
