#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// 화면 색을 플랫폼과 상관없이 적어 두는 값 (sRGB, 0~1). 맥은 NSColor, iPad 는 UIColor 로 바꿔 쓴다.
public struct RGBA: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

// MARK: - 의미 있는 색 (Semantic highlight)
// 색을 "예쁜 색"이 아니라 "의미"로 고정한다.
// 매번 어떤 색을 쓸지 고민하는 결정 피로를 없애고, 색 자체가 나중에 필터·카드 생성의 기준이 된다.

public enum Mark: String, Codable, CaseIterable, Identifiable, Sendable {
    case key          // 핵심 → 카드 생성
    case definition   // 정의 → 카드 생성
    case example      // 예시
    case confusion    // 모르겠음 → "헷갈린 곳" 목록

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .key: return "핵심"
        case .definition: return "정의"
        case .example: return "예시"
        case .confusion: return "모르겠음"
        }
    }

    public var hint: String {
        switch self {
        case .key: return "칠하면 복습 카드가 만들어져요"
        case .definition: return "용어나 정의에 써요. 칠하면 카드가 만들어져요"
        case .example: return "표시만 하고 카드는 안 만들어요"
        case .confusion: return "이해 안 되는 곳에 써요. 오른쪽 패널에 따로 모여요"
        }
    }

    public var makesCard: Bool { self == .key || self == .definition }

    /// 색을 구별하기 어려워도 알 수 있게 종류마다 다른 모양 (SF Symbols)
    public var symbol: String {
        switch self {
        case .key: return "star.fill"
        case .definition: return "book.closed.fill"
        case .example: return "lightbulb.fill"
        case .confusion: return "questionmark"
        }
    }

    public var shortcut: String {
        switch self {
        case .key: return "1"
        case .definition: return "2"
        case .example: return "3"
        case .confusion: return "4"
        }
    }

    /// 페이지 위 형광펜 색 (반투명)
    public var highlightRGBA: RGBA {
        switch self {
        case .key: return RGBA(1.00, 0.85, 0.20, 0.55)
        case .definition: return RGBA(0.45, 0.72, 1.00, 0.50)
        case .example: return RGBA(0.45, 0.85, 0.50, 0.50)
        case .confusion: return RGBA(1.00, 0.45, 0.45, 0.50)
        }
    }

    /// 펜·가림막·UI 에 쓰는 진한 색
    public var solidRGBA: RGBA {
        switch self {
        case .key: return RGBA(0.90, 0.62, 0.00)
        case .definition: return RGBA(0.16, 0.46, 0.92)
        case .example: return RGBA(0.16, 0.62, 0.32)
        case .confusion: return RGBA(0.88, 0.22, 0.22)
        }
    }
}

/// 가리개 카드 색
public enum ThemeColors {
    public static let occlusion = RGBA(0.96, 0.52, 0.12)
}

// MARK: - PDF 주석에 심는 태그
// PDF 안의 주석(/T 필드)에 카드 ID 를 심어 두면, 파일을 옮기거나 다른 앱에서 열었다 와도 연결이 유지된다.

public enum TagKind: String, Sendable {
    case highlight = "hl"
    case occlusion = "occ"
    case question = "q"
    /// 문제 카드의 문제 영역 (v0.11). 예전 앱은 모르는 태그라 보통 주석으로 둔다.
    case problem = "prob"
}

public struct EngramTag: Equatable, Sendable {
    public let kind: TagKind
    public let mark: Mark?
    public let id: UUID

    public init(kind: TagKind, mark: Mark?, id: UUID) {
        self.kind = kind
        self.mark = mark
        self.id = id
    }

    public init?(_ raw: String?) {
        guard let raw, raw.hasPrefix("engram|") else { return nil }
        let parts = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4,
              let kind = TagKind(rawValue: parts[1]),
              let id = UUID(uuidString: parts[3]) else { return nil }
        self.kind = kind
        self.mark = Mark(rawValue: parts[2])
        self.id = id
    }

    public var string: String {
        "engram|\(kind.rawValue)|\(mark?.rawValue ?? "-")|\(id.uuidString)"
    }
}

// MARK: - 문서

public struct DocumentRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var path: String
    public var bookmark: Data?
    public var pageCount: Int
    public var lastPage: Int = 0
    public var addedAt: Date = Date()
    public var lastOpened: Date?
    /// 페이지별 실제로 머문 시간(초) — 메타인지용 "주의 지도"
    public var pageSeconds: [Int: Double] = [:]
    /// 페이지별 "내 말로 요약" — 생성 효과
    public var pageSummaries: [Int: String] = [:]
    /// PDF 가 아닌 파일에서 가져왔으면 원본 정보 (PDF 는 nil)
    public var source: SourceInfo? = nil
    /// 들어 있는 폴더 (nil = 폴더 밖)
    public var folderID: UUID? = nil
    /// 책갈피한 페이지 번호
    public var bookmarks: [Int]? = nil
    /// 튜토리얼 연습 문서 — 카드가 실제 복습·통계에 섞이지 않는다
    public var isPractice: Bool? = nil
    /// 글자 없는 페이지(스캔본)를 이미 인식했거나, 묻지 말라고 했는지
    public var textChecked: Bool? = nil
    /// 과목 (StudySubject.rawValue). nil 이면 기본 복습. 문자열로 두는 건 나중에 과목이 늘어도 예전 앱이 파일을 읽을 수 있게.
    public var subject: String? = nil
    /// 처음 열 때 카드 후보를 알려 줬는지 (한 번만 알린다)
    public var suggestionsSeen: Bool? = nil

    public init(id: UUID, title: String, path: String, bookmark: Data? = nil, pageCount: Int,
                lastPage: Int = 0, addedAt: Date = Date(), lastOpened: Date? = nil,
                pageSeconds: [Int: Double] = [:], pageSummaries: [Int: String] = [:],
                source: SourceInfo? = nil, folderID: UUID? = nil, bookmarks: [Int]? = nil,
                isPractice: Bool? = nil, textChecked: Bool? = nil, subject: String? = nil) {
        self.id = id
        self.title = title
        self.path = path
        self.bookmark = bookmark
        self.pageCount = pageCount
        self.lastPage = lastPage
        self.addedAt = addedAt
        self.lastOpened = lastOpened
        self.pageSeconds = pageSeconds
        self.pageSummaries = pageSummaries
        self.source = source
        self.folderID = folderID
        self.bookmarks = bookmarks
        self.isPractice = isPractice
        self.textChecked = textChecked
        self.subject = subject
    }

    public var subjectKind: StudySubject? { subject.flatMap(StudySubject.init(rawValue:)) }

    public var practice: Bool { isPractice == true }
    public var isImported: Bool { source != nil }

    public var progress: Double {
        guard pageCount > 0 else { return 0 }
        return Double(lastPage + 1) / Double(pageCount)
    }

    public var totalSeconds: Double { pageSeconds.values.reduce(0, +) }
}

// MARK: - 폴더

public struct Folder: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var colorIndex: Int
    /// 시험 날짜 — 홈과 폴더 화면에 D-day 로 보인다
    public var examDate: Date?
    public var createdAt: Date
    /// 이 폴더 문서의 기본 과목 — 과목을 안 정한 문서를 넣으면 이 과목이 된다
    public var subject: String? = nil

    public init(id: UUID, name: String, colorIndex: Int, examDate: Date? = nil, createdAt: Date,
                subject: String? = nil) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.examDate = examDate
        self.createdAt = createdAt
        self.subject = subject
    }

    /// 폴더 색 개수 (화면마다 같은 순서로 색을 둔다)
    public static let paletteCount = 9

    public var paletteIndex: Int {
        ((colorIndex % Folder.paletteCount) + Folder.paletteCount) % Folder.paletteCount
    }

    /// 시험까지 남은 날 (지났으면 음수)
    public var daysLeft: Int? {
        guard let exam = examDate else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: exam)).day
    }

    public var ddayLabel: String? {
        guard let d = daysLeft else { return nil }
        if d > 0 { return "D-\(d)" }
        if d == 0 { return "D-DAY" }
        return "D+\(-d)"
    }
}

// MARK: - 복습 기록

/// 어디서 떠올렸는지. 나중에 내 기록으로 FSRS 를 맞추거나 통계를 낼 때 가려 쓴다.
public enum ReviewKind: Int, Codable, Sendable, CaseIterable {
    /// 복습 화면에서 일정대로 푼 것
    case review = 0
    /// 몰아보기 (일정에 영향 없음)
    case cram = 1
    /// 다시 읽기 전에 먼저 풀어 본 것 (사전 질문·몸풀기, 일정에 영향 없음)
    case pretest = 2
    /// 리더의 가리기 모드에서 떠올린 것 (일정에 들어감)
    case cover = 3
    /// 페이지를 덮고 쓴 다음 칠한 곳과 비교한 것 (일정에 영향 없음)
    case coverWrite = 4

    /// 복습 일정을 바꾸는 종류인지
    public var affectsSchedule: Bool { self == .review || self == .cover }

    public var label: String {
        switch self {
        case .review: return "복습"
        case .cram: return "몰아보기"
        case .pretest: return "먼저 떠올리기"
        case .cover: return "가리기"
        case .coverWrite: return "덮고 쓰기"
        }
    }
}

/// 카드 한 장을 한 번 풀 때마다 남는 기록 (공부 기록 달력에서 그날 무엇을 했는지 보여 준다)
public struct ReviewEvent: Codable, Equatable, Sendable {
    public var cardID: UUID
    public var docID: UUID
    public var date: Date
    public var rating: Int
    public var seconds: Double
    /// 몰아보기(일정에 영향 없음)였는지. v0.9 부터는 kind 로 정해지고, 예전 기록과 맞추려고 남겨 둔다.
    public var cram: Bool?
    /// 어디서 떠올렸는지 (v0.9 부터). 복습·몰아보기는 cram 만으로 알 수 있어서 nil 로 둔다 —
    /// 그래야 예전 기록과 새 기록이 같은 모양이고, 저장했다 읽어도 똑같이 돌아온다.
    public var kind: ReviewKind?
    /// 정답을 보기 전에 고른 확신도 (고르지 않았으면 nil)
    public var confidence: Confidence?
    /// 문제를 틀렸을 때 고른 이유 (v0.11)
    public var mistake: MistakeReason?

    enum CodingKeys: String, CodingKey {
        case cardID = "c", docID = "d", date = "t", rating = "r", seconds = "s", cram = "x"
        case kind = "k", confidence = "f", mistake = "m"
    }

    public init(cardID: UUID, docID: UUID, date: Date, rating: Int, seconds: Double, cram: Bool? = nil,
                kind: ReviewKind? = nil, confidence: Confidence? = nil, mistake: MistakeReason? = nil) {
        self.cardID = cardID
        self.docID = docID
        self.date = date
        self.rating = rating
        self.seconds = seconds
        self.cram = cram
        self.kind = kind
        self.confidence = confidence
        self.mistake = mistake
    }

    /// 종류를 주면 cram 은 거기서 정한다
    public init(cardID: UUID, docID: UUID, date: Date, rating: Int, seconds: Double,
                kind: ReviewKind, confidence: Confidence? = nil, mistake: MistakeReason? = nil) {
        self.init(cardID: cardID, docID: docID, date: date, rating: rating, seconds: seconds,
                  cram: kind.affectsSchedule ? nil : true,
                  kind: kind == .review || kind == .cram ? nil : kind, confidence: confidence, mistake: mistake)
    }

    /// 예전 기록(kind 없음)도 포함해서 이 기록의 종류
    public var effectiveKind: ReviewKind { kind ?? (cram == true ? .cram : .review) }
}

public struct SourceFile: Codable, Equatable, Sendable {
    public var path: String
    public var bookmark: Data?

    public init(path: String, bookmark: Data? = nil) {
        self.path = path
        self.bookmark = bookmark
    }
}

public struct SourceInfo: Codable, Equatable, Sendable {
    public var kind: String
    public var files: [SourceFile]
    public var importedAt: Date
    public var modified: Date?

    public init(kind: String, files: [SourceFile], importedAt: Date, modified: Date? = nil) {
        self.kind = kind
        self.files = files
        self.importedAt = importedAt
        self.modified = modified
    }
}

// MARK: - 카드

public enum CardKind: String, Codable, Sendable {
    case cloze       // 형광펜 → 빈칸
    case question    // 질문 도구 → Q/A
    case occlusion   // 가리개 도구 → 이미지 가림

    /// 모르는 값은 질문 카드로 읽는다. 종류가 늘어도 라이브러리 전체를 못 읽는 일이 없게.
    /// (v0.11 부터. 문제·서술형·순서 카드는 종류를 늘리지 않고 Card 의 선택 필드로 둔다.
    ///  더 예전 앱은 모르는 종류를 만나면 라이브러리를 통째로 못 읽기 때문이다.)
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CardKind(rawValue: raw) ?? .question
    }
}

public enum SRSPhase: String, Codable, Sendable {
    case new, learning, review, relearning

    public var label: String {
        switch self {
        case .new: return "새 카드"
        case .learning: return "익히는 중"
        case .review: return "복습"
        case .relearning: return "다시 익히는 중"
        }
    }
}

public struct SRSState: Codable, Equatable, Sendable {
    public var phase: SRSPhase = .new
    public var due: Date = Date()
    public var stability: Double = 0
    public var difficulty: Double = 0
    public var reps: Int = 0
    public var lapses: Int = 0
    public var lastReview: Date?
    /// 익히는 단계·다시 익히는 단계에서 몇 번째 단계인지 (그 밖에는 nil)
    public var step: Int? = nil

    public init(phase: SRSPhase = .new, due: Date = Date(), stability: Double = 0, difficulty: Double = 0,
                reps: Int = 0, lapses: Int = 0, lastReview: Date? = nil, step: Int? = nil) {
        self.phase = phase
        self.due = due
        self.stability = stability
        self.difficulty = difficulty
        self.reps = reps
        self.lapses = lapses
        self.lastReview = lastReview
        self.step = step
    }
}

public struct Card: Codable, Identifiable, Equatable, Sendable {
    /// 이만큼 잊으면 '자꾸 잊는 카드'로 표시
    public static let leechThreshold = 4

    public var id: UUID
    public var docID: UUID
    public var page: Int
    public var kind: CardKind
    public var mark: Mark?
    /// cloze: 문맥 문장 / question: 질문
    public var prompt: String
    /// cloze: 가려질 부분 / question: 답
    public var answer: String
    /// 페이지 좌표계의 영역 (이미지 카드용)
    public var rect: CGRect?
    public var createdAt: Date = Date()
    public var srs = SRSState()
    /// 보류 — 복습에 나오지 않음 (옵셔널: 예전 저장 파일과 호환)
    public var suspended: Bool? = nil
    /// 복습하다 남긴 내 설명 (틀린 이유, 원리, 하위 목표 등) — 다음 복습 때 뒷면에 같이 보인다
    public var note: String? = nil
    /// 문제 카드 (v0.11): rect 가 문제 영역, 이것이 정답. 종류(kind)는 가리개로 둔다.
    public var problem: ProblemSpec? = nil
    /// 서술형 카드 (v0.11): 답에 꼭 들어가야 할 요소. 종류는 질문, answer 는 모범 답안.
    public var rubric: [String]? = nil
    /// 순서 카드 (v0.11): 맞는 순서의 단계. 종류는 질문, answer 는 단계를 줄마다 적은 것.
    public var steps: [String]? = nil
    /// 그려서 떠올리기 (v0.11): 가리개 카드에서 무엇을 그릴지 안내. 있으면 iPad 복습에서 그려 보기를 먼저 권한다.
    public var sketch: String? = nil
    /// 일정을 처음부터 다시 시작한 때 (v0.12). 동기화에서 기록으로 일정을 다시 풀 때 이보다 앞선 복습은 빼고 센다.
    public var resetAt: Date? = nil

    public init(id: UUID, docID: UUID, page: Int, kind: CardKind, mark: Mark? = nil,
                prompt: String, answer: String, rect: CGRect? = nil, createdAt: Date = Date(),
                srs: SRSState = SRSState(), suspended: Bool? = nil, note: String? = nil,
                problem: ProblemSpec? = nil, rubric: [String]? = nil, steps: [String]? = nil,
                sketch: String? = nil) {
        self.id = id
        self.docID = docID
        self.page = page
        self.kind = kind
        self.mark = mark
        self.prompt = prompt
        self.answer = answer
        self.rect = rect
        self.createdAt = createdAt
        self.srs = srs
        self.suspended = suspended
        self.note = note
        self.problem = problem
        self.rubric = rubric
        self.steps = steps
        self.sketch = sketch
    }

    /// 화면에서 다루는 카드 모양. 종류(kind)에 v0.11 의 선택 필드를 더해 정한다.
    public var variant: CardVariant {
        if problem != nil { return .problem }
        if let steps, steps.count >= 2 { return .sequence }
        if let rubric, !rubric.isEmpty { return .essay }
        switch kind {
        case .cloze: return .cloze
        case .question: return .question
        case .occlusion: return .occlusion
        }
    }

    public var hasNote: Bool { !(note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var isSuspended: Bool { suspended == true }
    /// 여러 번 잊은 카드 — 카드 자체를 고쳐야 한다는 신호
    public var isLeech: Bool { srs.lapses >= Card.leechThreshold }

    public var kindLabel: String { variant.label }

    /// 지금 이 순간 떠올릴 확률 (FSRS)
    public func retrievability(now: Date = Date()) -> Double? {
        guard srs.phase != .new, let last = srs.lastReview, srs.stability > 0 else { return nil }
        return Scheduler.retrievability(elapsedDays: max(0, now.timeIntervalSince(last) / 86_400),
                                        stability: srs.stability)
    }

    public var tintRGBA: RGBA { mark?.solidRGBA ?? ThemeColors.occlusion }

    /// 텍스트로 보여줄 수 있는 빈칸 카드인지 (수식처럼 텍스트 추출이 깨지는 경우 이미지로)
    public var hasTextCloze: Bool {
        kind == .cloze && !prompt.isEmpty && prompt.contains(answer)
    }

    public var summary: String {
        switch variant {
        case .cloze: return answer
        case .question, .essay, .sequence: return prompt
        case .occlusion: return "가리개 카드"
        case .problem:
            if let topic = problem?.topic, !topic.isEmpty { return "문제 · \(topic)" }
            return "p.\(page + 1) 문제"
        }
    }

    public var symbol: String { variant.symbol }
}

/// 카드 모양
public enum CardVariant: String, Sendable, CaseIterable {
    case cloze, question, occlusion
    /// 기출 문제 영역 + 정답
    case problem
    /// 서술형: 채점 기준이 있는 질문
    case essay
    /// 순서 맞추기: 단계를 맞는 순서로
    case sequence

    public var label: String {
        switch self {
        case .cloze: return "빈칸"
        case .question: return "질문"
        case .occlusion: return "가리개"
        case .problem: return "문제"
        case .essay: return "서술형"
        case .sequence: return "순서"
        }
    }

    public var symbol: String {
        switch self {
        case .cloze: return "highlighter"
        case .question: return "questionmark.bubble"
        case .occlusion: return "rectangle.dashed"
        case .problem: return "pencil.and.list.clipboard"
        case .essay: return "text.badge.checkmark"
        case .sequence: return "list.number"
        }
    }
}
