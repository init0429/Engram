import Foundation

/// 프로필에 맞춰 한 번에 깔아 주는 학습 과정: 과목 폴더와 과목별 복습 단계 연결.
///
/// 교재 내용은 넣지 않는다 (저작권). 과목 틀과 공부 방법만 둔다.
/// 과목 이름은 2022 개정 교육과정(2025년 고1부터)과 2028학년도 수능 체제를 따른다.
/// 코드 안에 두는 이유: 앱 번들 리소스를 따로 챙기지 않아도 되고, 테스트로 바로 확인할 수 있다.
/// 새 과정을 더하고 싶으면 `catalog` 에 한 줄을 더하는 것으로 기여할 수 있다.
public struct StudyPreset: Identifiable, Equatable, Sendable {
    /// 만들 폴더 하나
    public struct FolderPlan: Identifiable, Hashable, Sendable {
        public var name: String
        /// 이 폴더 문서의 기본 과목 (과목별 복습 단계를 켜면 이 단계로 푼다)
        public var subject: StudySubject?
        /// 처음부터 골라 둘지 (탐구처럼 사람마다 다른 것은 꺼 둔다)
        public var defaultOn: Bool
        /// 같은 자격증의 필기·실기처럼 한 줄로 묶어 보여 줄 이름 (화면에는 나머지 부분만 쓴다)
        public var group: String?

        public var id: String { name }

        /// 묶음 안에서 보여 줄 짧은 이름 ("전기기능사 필기" → "필기")
        public var shortName: String {
            guard let group, name.hasPrefix(group) else { return name }
            let rest = name.dropFirst(group.count).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? name : rest
        }

        public init(_ name: String, _ subject: StudySubject?, on defaultOn: Bool = true, group: String? = nil) {
            self.name = name
            self.subject = subject
            self.defaultOn = defaultOn
            self.group = group
        }
    }

    public var id: String
    public var title: String
    public var detail: String
    public var folders: [FolderPlan]

    public init(id: String, title: String, detail: String, folders: [FolderPlan]) {
        self.id = id
        self.title = title
        self.detail = detail
        self.folders = folders
    }
}

// MARK: - 과정 목록

extension StudyPreset {
    public static let middleSchool = StudyPreset(
        id: "middle", title: "중학교 주요 과목",
        detail: "단원이 끝날 때마다 칠해서 카드를 만들고, 시험 전 몰아서 보기보다 매일 조금씩 복습해요.",
        folders: [
            .init("국어", .korean), .init("영어", .language), .init("수학", .math),
            .init("과학", .science), .init("사회", .social), .init("역사", .social),
        ])

    public static let highCommon = StudyPreset(
        id: "high-common", title: "고1 공통과목",
        detail: "2022 개정 교육과정의 고1 공통과목이에요. 수학은 단원을 섞어서 풀 때 실력이 더 붙어요.",
        folders: [
            .init("공통국어", .korean), .init("공통수학", .math), .init("공통영어", .language),
            .init("한국사", .social), .init("통합사회", .social), .init("통합과학", .science),
        ])

    public static let highElective = StudyPreset(
        id: "high-elective", title: "고2·3 일반선택",
        detail: "듣는 과목만 골라요. 탐구 과목은 학교마다 달라서 꺼 뒀어요.",
        folders: [
            .init("화법과 언어", .korean), .init("독서와 작문", .korean), .init("문학", .korean),
            .init("대수", .math), .init("미적분Ⅰ", .math), .init("확률과 통계", .math),
            .init("영어Ⅰ", .language), .init("영어Ⅱ", .language),
            .init("물리학", .science, on: false), .init("화학", .science, on: false),
            .init("생명과학", .science, on: false), .init("지구과학", .science, on: false),
            .init("세계시민과 지리", .social, on: false), .init("세계사", .social, on: false),
            .init("사회와 문화", .social, on: false), .init("현대사회와 윤리", .social, on: false),
        ])

    public static let suneung2028 = StudyPreset(
        id: "suneung-2028", title: "2028학년도 수능",
        detail: "2028학년도 수능부터는 선택과목 없이 모두 같은 과목을 보고, 탐구는 통합사회와 통합과학을 봐요.",
        folders: [
            .init("수능 국어", .korean), .init("수능 수학", .math), .init("수능 영어", .language),
            .init("수능 한국사", .social), .init("수능 통합사회", .social), .init("수능 통합과학", .science),
        ])

    public static let university = StudyPreset(
        id: "university", title: "대학 전공",
        detail: "과목마다 폴더를 두고 시험 날짜를 넣으면 D-day에 맞춰 볼 수 있어요. 폴더 이름은 듣는 과목으로 바꿔요.",
        folders: [.init("전공 과목 1", nil), .init("전공 과목 2", nil), .init("교양", nil)])

    public static let language = StudyPreset(
        id: "language", title: "어학",
        detail: "낱말은 뜻 보고 낱말 떠올리기(설정 › 복습)까지 하면 더 오래 남아요.",
        folders: [.init("어학 단어", .language), .init("어학 문법·표현", .language)])

    public static let certificate = StudyPreset(
        id: "certificate", title: "자격증",
        detail: "필기와 실기를 나눠 두고, 시험 날짜를 폴더에 넣어요. 기출문제를 칠해서 카드로 만들어요.",
        folders: [.init("자격증 필기", nil), .init("자격증 실기", nil)])

    /// 직업계고 2·3학년 내신: 보통 교과와 전공 교과
    public static let vocationalSchool = StudyPreset(
        id: "vocational-school", title: "직업계고 내신",
        detail: "전공 교과서와 NCS 학습모듈(ncs.go.kr)을 PDF로 가져와 칠하면 돼요.",
        folders: [.init("보통 교과", nil), .init("전공 교과", nil)])

    /// 직업계고 전공 분야별 자격증 (필기·실기 나눠서)
    public static func vocationalCertificates(_ field: VocationalField) -> StudyPreset? {
        let names = field.certificates
        guard !names.isEmpty else { return nil }
        let subject = field.subject
        var folders: [FolderPlan] = []
        for (i, name) in names.enumerated() {
            // 첫 자격증만 골라 둔다 — 나머지는 준비하는 것만 고른다
            folders.append(.init("\(name) 필기", subject, on: i == 0, group: name))
            folders.append(.init("\(name) 실기", nil, on: i == 0, group: name))
        }
        return StudyPreset(
            id: "vocational-\(field.rawValue)", title: "\(field.label) 자격증",
            detail: "\(field.label) 분야에서 많이 보는 국가기술자격이에요. 실기는 작업 순서와 안전 수칙을 카드로 만들어요.",
            folders: folders)
    }

    /// 프로필에 맞는 과정 (보여 주는 순서대로)
    public static func recommended(for profile: StudyProfile) -> [StudyPreset] {
        var out: [StudyPreset] = []
        let g = profile.goals
        switch profile.stage {
        case .middle:
            if g.contains(.schoolExam) { out.append(middleSchool) }
        case .highGeneral:
            if g.contains(.schoolExam) { out.append((profile.grade ?? 1) <= 1 ? highCommon : highElective) }
            if g.contains(.suneung) { out.append(suneung2028) }
        case .highVocational:
            if g.contains(.schoolExam) { out.append((profile.grade ?? 1) <= 1 ? highCommon : vocationalSchool) }
            if g.contains(.certificate) {
                out.append(profile.field.flatMap(vocationalCertificates) ?? certificate)
            }
            if g.contains(.suneung) { out.append(suneung2028) }
        case .university:
            if g.contains(.major) || g.contains(.schoolExam) { out.append(university) }
            if g.contains(.certificate) { out.append(certificate) }
        case .retake:
            if g.contains(.suneung) || g.contains(.schoolExam) { out.append(suneung2028) }
        case .adult:
            if g.contains(.certificate) { out.append(certificate) }
            if g.contains(.major) { out.append(university) }
        }
        if g.contains(.language) { out.append(language) }
        return out
    }

    /// 만들 폴더: 고른 것 중 이미 있는 이름(띄어쓰기·대소문자 무시)과 겹치는 것을 뺀다. 순서는 과정 순서.
    public static func foldersToCreate(from presets: [StudyPreset], chosen: Set<String>,
                                       existing: [String]) -> [FolderPlan] {
        var seen = Set(existing.map(normalized))
        var out: [FolderPlan] = []
        for preset in presets {
            for f in preset.folders where chosen.contains(f.name) && seen.insert(normalized(f.name)).inserted {
                out.append(f)
            }
        }
        return out
    }

    /// 화면에 보여 줄 줄: 묶음이 있으면 묶음마다 한 줄, 없으면 이름 없는 한 줄
    public var rows: [(group: String?, folders: [FolderPlan])] {
        var out: [(group: String?, folders: [FolderPlan])] = []
        for f in folders {
            if let last = out.last, last.group == f.group {
                out[out.count - 1].folders.append(f)
            } else {
                out.append((f.group, [f]))
            }
        }
        return out
    }

    public static func normalized(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace }
    }
}

// MARK: - 직업계고 분야별 자격증

extension VocationalField {
    /// 이 분야 학생이 많이 보는 국가기술자격 (기능사 위주). 모르는 분야는 비워 두고 '자격증' 과정을 쓴다.
    public var certificates: [String] {
        switch self {
        case .machine: return ["컴퓨터응용선반기능사", "컴퓨터응용밀링기능사", "전산응용기계제도기능사", "용접기능사"]
        case .electric: return ["전기기능사"]
        case .electronic: return ["전자기기기능사", "전자캐드기능사"]
        case .software: return ["정보처리기능사", "정보기기운용기능사"]
        case .automotive: return ["자동차정비기능사"]
        case .construction: return ["전산응용건축제도기능사", "전산응용토목제도기능사", "측량기능사"]
        case .chemistry: return ["화학분석기능사", "위험물기능사"]
        case .cooking: return ["한식조리기능사", "양식조리기능사", "제과기능사", "제빵기능사"]
        case .design: return ["컴퓨터그래픽스운용기능사"]
        case .business: return ["전산회계운용사", "컴퓨터활용능력", "워드프로세서"]
        case .beauty: return ["미용사(일반)", "미용사(네일)", "미용사(피부)"]
        case .agriculture: return ["유기농업기능사", "식품가공기능사"]
        case .semiconductor, .other: return []
        }
    }

    /// 필기 폴더의 기본 과목
    public var subject: StudySubject? {
        switch self {
        case .software: return .computing
        case .chemistry: return .science
        default: return nil
        }
    }
}
