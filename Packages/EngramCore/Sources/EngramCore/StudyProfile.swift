import Foundation

/// 처음 켤 때 설문으로 만드는 '나'. 하루 새 카드 수 같은 기본값과, 뒤에 붙을 학습 과정 프리셋을 고르는 데 쓴다.
/// 설문은 건너뛸 수 있고 설정에서 언제든 고친다. 기기 밖으로 보내지 않는다.
public struct StudyProfile: Codable, Equatable, Sendable {
    /// 지금 나
    public enum Stage: String, Codable, Sendable, CaseIterable, Identifiable {
        case middle, highGeneral, highVocational, university, retake, adult

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .middle: return "중학생"
            case .highGeneral: return "고등학생 (일반고)"
            case .highVocational: return "고등학생 (특성화고·마이스터고)"
            case .university: return "대학생"
            case .retake: return "N수생"
            case .adult: return "자격증·직장인"
            }
        }

        public var symbol: String {
            switch self {
            case .middle: return "backpack"
            case .highGeneral: return "book"
            case .highVocational: return "wrench.and.screwdriver"
            case .university: return "graduationcap"
            case .retake: return "arrow.clockwise"
            case .adult: return "briefcase"
            }
        }

        /// 고를 수 있는 학년 (없으면 학년을 묻지 않는다)
        public var grades: ClosedRange<Int>? {
            switch self {
            case .middle, .highGeneral, .highVocational: return 1...3
            case .university: return 1...4
            case .retake, .adult: return nil
            }
        }

        /// 전공 분야를 물을지
        public var asksField: Bool { self == .highVocational }
    }

    /// 무엇을 준비하는지 (여러 개)
    public enum Goal: String, Codable, Sendable, CaseIterable, Identifiable {
        case schoolExam, suneung, certificate, major, language

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .schoolExam: return "내신"
            case .suneung: return "수능"
            case .certificate: return "자격증"
            case .major: return "전공 공부"
            case .language: return "어학"
            }
        }
    }

    /// 간격 복습을 써 본 적
    public enum Experience: String, Codable, Sendable, CaseIterable, Identifiable {
        case beginner, tried, regular

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .beginner: return "처음이에요"
            case .tried: return "조금 써 봤어요"
            case .regular: return "자주 써요 (Anki 같은 앱)"
            }
        }
    }

    public var stage: Stage
    public var grade: Int?
    public var goals: Set<Goal>
    /// 특성화고·마이스터고 전공 분야
    public var field: VocationalField?
    public var experience: Experience
    /// 하루에 쓸 수 있는 시간 (분)
    public var minutesPerDay: Int
    public var createdAt: Date

    public init(stage: Stage, grade: Int? = nil, goals: Set<Goal>? = nil, field: VocationalField? = nil,
                experience: Experience = .beginner, minutesPerDay: Int = 30, createdAt: Date = Date()) {
        self.stage = stage
        self.grade = stage.grades.flatMap { range in grade.map { min(max($0, range.lowerBound), range.upperBound) } }
        self.goals = goals ?? StudyProfile.defaultGoals(stage: stage, grade: grade)
        self.field = stage.asksField ? field : nil
        self.experience = experience
        self.minutesPerDay = min(max(minutesPerDay, 5), 240)
        self.createdAt = createdAt
    }

    /// 설문에서 미리 골라 둘 목표
    public static func defaultGoals(stage: Stage, grade: Int?) -> Set<Goal> {
        switch stage {
        case .middle: return [.schoolExam]
        case .highGeneral: return grade == 3 ? [.schoolExam, .suneung] : [.schoolExam]
        case .highVocational: return [.schoolExam, .certificate]
        case .university: return [.major]
        case .retake: return [.suneung]
        case .adult: return [.certificate]
        }
    }

    /// 설문에 보여 줄 하루 시간 선택지 (분)
    public static let minuteChoices = [10, 20, 30, 45, 60, 90]

    /// 한 줄 요약: "고등학생 (일반고) 2학년 · 내신·수능 · 하루 30분"
    public var summary: String {
        var parts: [String] = []
        var who = stage.label
        if let grade { who += " \(grade)학년" }
        if let field { who += " · \(field.label)" }
        parts.append(who)
        let g = Goal.allCases.filter { goals.contains($0) }.map(\.label)
        if !g.isEmpty { parts.append(g.joined(separator: "·")) }
        parts.append("하루 \(minutesPerDay)분")
        return parts.joined(separator: " · ")
    }
}

/// 특성화고·마이스터고 전공 분야. NCS 대분류를 학생이 고르기 쉬운 이름으로 묶었다.
public enum VocationalField: String, Codable, Sendable, CaseIterable, Identifiable {
    case machine, electric, electronic, software, semiconductor, automotive, construction, chemistry
    case cooking, design, business, beauty, agriculture, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .machine: return "기계"
        case .electric: return "전기"
        case .electronic: return "전자"
        case .software: return "정보통신·소프트웨어"
        case .semiconductor: return "반도체"
        case .automotive: return "자동차"
        case .construction: return "건축·토목"
        case .chemistry: return "화학·바이오"
        case .cooking: return "조리·제과제빵"
        case .design: return "디자인"
        case .business: return "경영·회계·사무"
        case .beauty: return "미용"
        case .agriculture: return "농업·식품"
        case .other: return "그 밖의 분야"
        }
    }
}

/// 프로필에서 나온 추천 설정. 설문 마지막에 보여 주고, 사용자가 고른 것만 적용한다.
public struct ProfileRecommendation: Equatable, Sendable {
    /// 하루 새 카드 수
    public var newPerDay: Int
    /// 평가를 두 버튼(다시 / 알았어요)으로
    public var twoButtons: Bool

    /// 새 카드 한 장을 처음 볼 때 드는 시간 (초)
    public static let secondsPerNewCard = 30.0
    /// 새 카드 한 장이 자리 잡은 뒤에도 하루 복습에 더하는 장 수 (어림값)
    public static let reviewsPerNewCard = 7.0
    /// 복습 한 장에 드는 시간 (초)
    public static let secondsPerReview = 15.0

    public init(newPerDay: Int, twoButtons: Bool) {
        self.newPerDay = newPerDay
        self.twoButtons = twoButtons
    }

    public init(_ profile: StudyProfile) {
        newPerDay = ProfileRecommendation.newPerDay(minutes: profile.minutesPerDay)
        // 간격 복습이 처음이면 '어려움·쉬움'을 고를 기준이 아직 없다. 다시 / 알았어요 둘로 시작한다.
        twoButtons = profile.experience == .beginner
    }

    /// 하루 시간 안에 새 카드와, 그 카드들이 쌓여서 생기는 복습까지 들어가도록 새 카드 수를 정한다.
    /// 새 카드 N장/일 → 하루에 N × (30초 + 7장 × 15초) 정도. 5~40장으로 자른다.
    public static func newPerDay(minutes: Int) -> Int {
        let perCard = secondsPerNewCard + reviewsPerNewCard * secondsPerReview
        let n = (Double(minutes) * 60 / perCard).rounded()
        return Int(min(max(n, 5), 40))
    }
}
