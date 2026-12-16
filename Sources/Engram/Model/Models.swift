import AppKit
import Foundation
import SwiftUI

// MARK: - 의미 있는 색 (Semantic highlight)
// 색을 "예쁜 색"이 아니라 "의미"로 고정한다.
// 매번 어떤 색을 쓸지 고민하는 결정 피로를 없애고, 색 자체가 나중에 필터·카드 생성의 기준이 된다.

enum Mark: String, Codable, CaseIterable, Identifiable {
    case key          // 핵심 → 카드 생성
    case definition   // 정의 → 카드 생성
    case example      // 예시
    case confusion    // 모르겠음 → "헷갈린 곳" 목록

    var id: String { rawValue }

    var label: String {
        switch self {
        case .key: return "핵심"
        case .definition: return "정의"
        case .example: return "예시"
        case .confusion: return "모르겠음"
        }
    }

    var hint: String {
        switch self {
        case .key: return "칠하면 복습 카드가 만들어져요"
        case .definition: return "용어나 정의에 써요. 칠하면 카드가 만들어져요"
        case .example: return "표시만 하고 카드는 안 만들어요"
        case .confusion: return "이해 안 되는 곳에 써요. 오른쪽 패널에 따로 모여요"
        }
    }

    var makesCard: Bool { self == .key || self == .definition }

    var shortcut: String {
        switch self {
        case .key: return "1"
        case .definition: return "2"
        case .example: return "3"
        case .confusion: return "4"
        }
    }

    /// 페이지 위 형광펜 색 (반투명)
    var highlightColor: NSColor {
        switch self {
        case .key: return NSColor(srgbRed: 1.00, green: 0.85, blue: 0.20, alpha: 0.55)
        case .definition: return NSColor(srgbRed: 0.45, green: 0.72, blue: 1.00, alpha: 0.50)
        case .example: return NSColor(srgbRed: 0.45, green: 0.85, blue: 0.50, alpha: 0.50)
        case .confusion: return NSColor(srgbRed: 1.00, green: 0.45, blue: 0.45, alpha: 0.50)
        }
    }

    /// 펜·가림막·UI 에 쓰는 진한 색
    var solidColor: NSColor {
        switch self {
        case .key: return NSColor(srgbRed: 0.90, green: 0.62, blue: 0.00, alpha: 1)
        case .definition: return NSColor(srgbRed: 0.16, green: 0.46, blue: 0.92, alpha: 1)
        case .example: return NSColor(srgbRed: 0.16, green: 0.62, blue: 0.32, alpha: 1)
        case .confusion: return NSColor(srgbRed: 0.88, green: 0.22, blue: 0.22, alpha: 1)
        }
    }

    var color: Color { Color(nsColor: solidColor) }
}

// MARK: - PDF 주석에 심는 태그
// PDF 안의 주석(/T 필드)에 카드 ID 를 심어 두면, 파일을 옮기거나 다른 앱에서 열었다 와도 연결이 유지된다.

enum TagKind: String {
    case highlight = "hl"
    case occlusion = "occ"
    case question = "q"
}

struct EngramTag {
    let kind: TagKind
    let mark: Mark?
    let id: UUID

    init(kind: TagKind, mark: Mark?, id: UUID) {
        self.kind = kind
        self.mark = mark
        self.id = id
    }

    init?(_ raw: String?) {
        guard let raw, raw.hasPrefix("engram|") else { return nil }
        let parts = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4,
              let kind = TagKind(rawValue: parts[1]),
              let id = UUID(uuidString: parts[3]) else { return nil }
        self.kind = kind
        self.mark = Mark(rawValue: parts[2])
        self.id = id
    }

    var string: String {
        "engram|\(kind.rawValue)|\(mark?.rawValue ?? "-")|\(id.uuidString)"
    }
}

// MARK: - 문서

struct DocumentRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var path: String
    var bookmark: Data?
    var pageCount: Int
    var lastPage: Int = 0
    var addedAt: Date = Date()
    var lastOpened: Date?
    /// 페이지별 실제로 머문 시간(초) — 메타인지용 "주의 지도"
    var pageSeconds: [Int: Double] = [:]
    /// 페이지별 "내 말로 요약" — 생성 효과
    var pageSummaries: [Int: String] = [:]
    /// PDF 가 아닌 파일에서 가져왔으면 원본 정보 (PDF 는 nil)
    var source: SourceInfo? = nil
    /// 들어 있는 폴더 (nil = 폴더 밖)
    var folderID: UUID? = nil
    /// 책갈피한 페이지 번호
    var bookmarks: [Int]? = nil
    /// 튜토리얼 연습 문서 — 카드가 실제 복습·통계에 섞이지 않는다
    var isPractice: Bool? = nil
    /// 글자 없는 페이지(스캔본)를 이미 인식했거나, 묻지 말라고 했는지
    var textChecked: Bool? = nil
    /// 과목 (StudySubject.rawValue). nil 이면 기본 복습. 문자열로 두는 건 나중에 과목이 늘어도 예전 앱이 파일을 읽을 수 있게.
    var subject: String? = nil

    var subjectKind: StudySubject? { subject.flatMap(StudySubject.init(rawValue:)) }

    var practice: Bool { isPractice == true }
    var isImported: Bool { source != nil }
    var importKind: ImportKind { source.flatMap { ImportKind(rawValue: $0.kind) } ?? .pdf }

    var progress: Double {
        guard pageCount > 0 else { return 0 }
        return Double(lastPage + 1) / Double(pageCount)
    }

    var totalSeconds: Double { pageSeconds.values.reduce(0, +) }
}

// MARK: - 폴더

struct Folder: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var colorIndex: Int
    /// 시험 날짜 — 홈과 폴더 화면에 D-day 로 보인다
    var examDate: Date?
    var createdAt: Date
    /// 이 폴더 문서의 기본 과목 — 과목을 안 정한 문서를 넣으면 이 과목이 된다
    var subject: String? = nil

    static let palette: [Color] = [.blue, .purple, .pink, .red, .orange, .yellow, .green, .teal, .gray]

    var color: Color { Folder.palette[((colorIndex % Folder.palette.count) + Folder.palette.count) % Folder.palette.count] }

    /// 시험까지 남은 날 (지났으면 음수)
    var daysLeft: Int? {
        guard let exam = examDate else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: exam)).day
    }

    var ddayLabel: String? {
        guard let d = daysLeft else { return nil }
        if d > 0 { return "D-\(d)" }
        if d == 0 { return "D-DAY" }
        return "D+\(-d)"
    }
}

// MARK: - 복습 기록

/// 카드 한 장을 한 번 풀 때마다 남는 기록 (공부 기록 달력에서 그날 무엇을 했는지 보여 준다)
struct ReviewEvent: Codable, Equatable {
    var cardID: UUID
    var docID: UUID
    var date: Date
    var rating: Int
    var seconds: Double
    /// 몰아보기(일정에 영향 없음)였는지
    var cram: Bool?

    enum CodingKeys: String, CodingKey {
        case cardID = "c", docID = "d", date = "t", rating = "r", seconds = "s", cram = "x"
    }
}

struct SourceFile: Codable, Equatable {
    var path: String
    var bookmark: Data?
}

struct SourceInfo: Codable, Equatable {
    var kind: String
    var files: [SourceFile]
    var importedAt: Date
    var modified: Date?
}

// MARK: - 카드

enum CardKind: String, Codable {
    case cloze       // 형광펜 → 빈칸
    case question    // 질문 도구 → Q/A
    case occlusion   // 가리개 도구 → 이미지 가림
}

enum SRSPhase: String, Codable {
    case new, learning, review, relearning

    var label: String {
        switch self {
        case .new: return "새 카드"
        case .learning: return "익히는 중"
        case .review: return "복습"
        case .relearning: return "다시 익히는 중"
        }
    }
}

struct SRSState: Codable, Equatable {
    var phase: SRSPhase = .new
    var due: Date = Date()
    var stability: Double = 0
    var difficulty: Double = 0
    var reps: Int = 0
    var lapses: Int = 0
    var lastReview: Date?
}

struct Card: Codable, Identifiable, Equatable {
    var id: UUID
    var docID: UUID
    var page: Int
    var kind: CardKind
    var mark: Mark?
    /// cloze: 문맥 문장 / question: 질문
    var prompt: String
    /// cloze: 가려질 부분 / question: 답
    var answer: String
    /// 페이지 좌표계의 영역 (이미지 카드용)
    var rect: CGRect?
    var createdAt: Date = Date()
    var srs = SRSState()
    /// 보류 — 복습에 나오지 않음 (옵셔널: 예전 저장 파일과 호환)
    var suspended: Bool? = nil
    /// 복습하다 남긴 내 설명 (틀린 이유, 원리, 하위 목표 등) — 다음 복습 때 뒷면에 같이 보인다
    var note: String? = nil

    var hasNote: Bool { !(note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isSuspended: Bool { suspended == true }
    /// 여러 번 잊은 카드 — 카드 자체를 고쳐야 한다는 신호
    var isLeech: Bool { srs.lapses >= StudySettings.leechThreshold }

    var kindLabel: String {
        switch kind {
        case .cloze: return "빈칸"
        case .question: return "질문"
        case .occlusion: return "가리개"
        }
    }

    /// 지금 이 순간 떠올릴 확률 (FSRS)
    func retrievability(now: Date = Date()) -> Double? {
        guard srs.phase != .new, let last = srs.lastReview, srs.stability > 0 else { return nil }
        return Scheduler.retrievability(elapsedDays: max(0, now.timeIntervalSince(last) / 86_400),
                                        stability: srs.stability)
    }

    var tint: NSColor { mark?.solidColor ?? Theme.occlusion }

    /// 텍스트로 보여줄 수 있는 빈칸 카드인지 (수식처럼 텍스트 추출이 깨지는 경우 이미지로)
    var hasTextCloze: Bool {
        kind == .cloze && !prompt.isEmpty && prompt.contains(answer)
    }

    var summary: String {
        switch kind {
        case .cloze: return answer
        case .question: return prompt
        case .occlusion: return "가리개 카드"
        }
    }

    var symbol: String {
        switch kind {
        case .cloze: return "highlighter"
        case .question: return "questionmark.bubble"
        case .occlusion: return "rectangle.dashed"
        }
    }
}

// MARK: - 텍스트 유틸

enum TextContext {
    static func normalize(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 하이라이트가 들어 있는 문장 전체를 찾는다. 빈칸 카드의 "문맥"이 된다.
    static func sentence(containing target: String, in pageText: String) -> String? {
        let full = normalize(pageText)
        let t = normalize(target)
        guard !t.isEmpty, let r = full.range(of: t) else { return nil }
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", "\u{2022}"]

        var start = r.lowerBound
        var steps = 0
        while start > full.startIndex && steps < 240 {
            let prev = full.index(before: start)
            if terminators.contains(full[prev]) { break }
            start = prev
            steps += 1
        }

        var end = r.upperBound
        steps = 0
        while end < full.endIndex && steps < 240 {
            let c = full[end]
            end = full.index(after: end)
            steps += 1
            if terminators.contains(c) { break }
        }

        let s = String(full[start..<end]).trimmingCharacters(in: .whitespaces)
        // 문맥이 하이라이트 자체와 거의 같으면 빈칸 카드로서 의미가 없다
        if s.count <= t.count + 4 { return nil }
        return s
    }

    /// 선택 범위(페이지 글자 기준)를 둘러싼 문장. 같은 말이 페이지에 여러 번 나와도 정확하다.
    static func sentence(around range: NSRange, in pageText: String) -> String? {
        let ns = pageText as NSString
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        let stops = CharacterSet(charactersIn: ".!?。！？\u{2022}")

        var start = range.location
        var steps = 0
        while start > 0 && steps < 300 {
            let c = ns.character(at: start - 1)
            if let scalar = Unicode.Scalar(c), stops.contains(scalar) { break }
            start -= 1
            steps += 1
        }
        var end = NSMaxRange(range)
        steps = 0
        while end < ns.length && steps < 300 {
            let c = ns.character(at: end)
            end += 1
            steps += 1
            if let scalar = Unicode.Scalar(c), stops.contains(scalar) { break }
        }
        let sentence = normalize(ns.substring(with: NSRange(location: start, length: end - start)))
        let answer = normalize(ns.substring(with: range))
        guard sentence.contains(answer), sentence.count > answer.count + 4 else { return nil }
        return sentence
    }

    static func clozeFront(_ card: Card) -> String {
        guard let r = card.prompt.range(of: card.answer) else { return card.prompt }
        let n = min(max(card.answer.count / 2, 3), 14)
        let blank = "［" + String(repeating: "\u{2003}", count: n) + "］"
        return card.prompt.replacingCharacters(in: r, with: blank)
    }
}

enum Theme {
    static let occlusion = NSColor(srgbRed: 0.96, green: 0.52, blue: 0.12, alpha: 1)
    static var occlusionColor: Color { Color(nsColor: occlusion) }
}

func roundedPath(_ r: CGRect, radius: CGFloat) -> CGPath {
    let rr = max(0, min(radius, r.width / 2 - 0.01, r.height / 2 - 0.01))
    return CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil)
}
