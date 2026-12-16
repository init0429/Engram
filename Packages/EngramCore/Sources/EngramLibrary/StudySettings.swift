import Foundation
import EngramCore
import Combine

/// 공부 방식 설정. 앱을 다시 켜도 유지된다.
public final class StudySettings: ObservableObject {
    public static let shared = StudySettings()

    /// 이만큼 잊으면 '자꾸 잊는 카드'로 표시
    public static let leechThreshold = Card.leechThreshold

    /// 공부 계획(알림 시간·요일·장소)이 바뀌면 부른다. 알림은 앱마다 따로 건다.
    public static var onPlanChange: (() -> Void)?

    private let defaults = UserDefaults.standard

    // MARK: 복습

    /// 목표 기억률 — 카드가 다시 나올 때 떠올릴 확률. 높을수록 자주 나온다.
    @Published public var retention: Double { didSet { defaults.set(retention, forKey: "study.retention") } }
    /// 하루에 새로 시작할 카드 수 (0 = 제한 없음) — 복습이 눈덩이처럼 불어나지 않게
    @Published public var newPerDay: Int { didSet { defaults.set(newPerDay, forKey: "study.newPerDay") } }
    /// 하루 복습 목표 (장, 0 = 목표 없음) — 공부 기록 달력의 색이 목표 기준으로 칠해진다
    @Published public var dailyGoal: Int { didSet { defaults.set(dailyGoal, forKey: "study.dailyGoal") } }
    /// 내 기록으로 맞춘 FSRS-6 매개변수 (nil 이면 기본값). 바꾸면 다음 복습부터 스케줄러가 쓴다.
    @Published public var fsrsParameters: [Double]? {
        didSet {
            if let p = fsrsParameters, FSRSOptimizer.isValid(p) {
                defaults.set(p, forKey: "study.fsrsParameters")
            } else {
                defaults.removeObject(forKey: "study.fsrsParameters")
            }
            Scheduler.parameters = fsrsParameters ?? FSRS.defaultParameters
        }
    }
    /// 마지막으로 맞춘 결과 (화면에 보여 준다)
    @Published public var fsrsFit: FSRSFitRecord? {
        didSet {
            if let fsrsFit, let data = try? JSONEncoder().encode(fsrsFit) {
                defaults.set(data, forKey: "study.fsrsFit")
            } else {
                defaults.removeObject(forKey: "study.fsrsFit")
            }
        }
    }
    /// 한 달에 한 번, 또는 기록이 두 배가 되면 저절로 다시 맞춘다
    @Published public var fsrsAutoFit: Bool { didSet { defaults.set(fsrsAutoFit, forKey: "study.fsrsAutoFit") } }
    /// 날마다 복습 양을 고르게 편다 (간격 흔들기 범위 안에서 복습이 적은 날을 고른다)
    @Published public var loadBalance: Bool { didSet { defaults.set(loadBalance, forKey: "study.loadBalance") } }
    /// 쉬는 요일 (1 = 일요일 … 7 = 토요일). 다른 날로 옮길 수 있으면 이날에는 복습을 잡지 않는다.
    @Published public var restDays: Set<Int> {
        didSet { defaults.set(Array(restDays).sorted(), forKey: "study.restDays") }
    }
    /// 복귀 모드: 며칠 쉬고 돌아와 밀린 복습을 며칠에 나눠서 낸다 (끝나면 nil)
    @Published public var comeback: ComebackPlan? {
        didSet {
            if let comeback, let data = try? JSONEncoder().encode(comeback) {
                defaults.set(data, forKey: "study.comeback")
            } else {
                defaults.removeObject(forKey: "study.comeback")
            }
        }
    }
    /// 사진을 가져올 때 글자를 인식해 형광펜·검색이 되게 할지
    @Published public var recognizeText: Bool { didSet { defaults.set(recognizeText, forKey: "import.ocr") } }

    // MARK: 떠올리기 방식

    /// 복습할 때 답을 직접 써 본다 — 속으로만 떠올릴 때보다 오래 남는다
    @Published public var typeAnswers: Bool { didSet { defaults.set(typeAnswers, forKey: "study.typeAnswers") } }
    /// 정답을 보기 전에 얼마나 확실한지(확실해요 / 아마도 / 모르겠어요) 고른다. 과목 단계가 묻는 카드는 늘 묻는다.
    @Published public var askConfidence: Bool { didSet { defaults.set(askConfidence, forKey: "study.askConfidence") } }
    /// 읽기를 마칠 때 다음 복습에서 얼마나 떠올릴지 묻고, 나중에 실제 결과와 견준다
    @Published public var askPrediction: Bool { didSet { defaults.set(askPrediction, forKey: "study.askPrediction") } }
    /// 평가를 두 버튼(다시 / 알았어요)으로
    @Published public var twoButtons: Bool { didSet { defaults.set(twoButtons, forKey: "study.twoButtons") } }
    /// 가리기 모드에서 확인한 결과를 복습 일정과 공부 기록에 넣는다
    @Published public var recallFeedback: Bool { didSet { defaults.set(recallFeedback, forKey: "study.recallFeedback") } }
    /// '내 말로 한 줄'을 처음 쓸 때 페이지를 덮는다
    @Published public var coverWhileSummarizing: Bool { didSet { defaults.set(coverWhileSummarizing, forKey: "study.coverSummary") } }
    /// 빈칸이 너무 길거나 너무 많이 칠했을 때 알려 준다. 끄면 안내를 꼭 필요한 것만 남긴다.
    @Published public var coaching: Bool { didSet { defaults.set(coaching, forKey: "study.coaching") } }
    /// 복습이 쌓이면 안내를 저절로 줄인다 (끄면 늘 자세히)
    @Published public var guidanceAuto: Bool { didSet { defaults.set(guidanceAuto, forKey: "study.guidanceAuto") } }
    /// 과목을 정하지 않은 문서의 복습 순서 (섞어서 / 문서 위에서부터)
    @Published public var reviewOrder: ReviewOrder { didSet { defaults.set(reviewOrder.rawValue, forKey: "study.reviewOrder") } }
    /// 외국어 질문 카드를 뒤집어서 (뜻 보고 낱말 떠올리기)
    @Published public var languageReverse: Bool { didSet { defaults.set(languageReverse, forKey: "study.languageReverse") } }
    /// 과목별 복습 단계 (수학·과학·국어·외국어·사회·컴퓨터 공학·의학). 기본은 꺼 둔다.
    /// 끄면 모든 문서가 과목 없는 기본 흐름(떠올리기 → 정답 → 평가)으로 풀린다. 정해 둔 과목은 지우지 않는다.
    @Published public var subjectStages: Bool { didSet { defaults.set(subjectStages, forKey: "study.subjectStages") } }

    // MARK: AI 도우미

    /// 카드 후보와 답 비교에 쓸 도우미. 기본은 기기 안 AI (쓸 수 없으면 규칙).
    @Published public var aiChoice: AssistantChoice { didSet { defaults.set(aiChoice.rawValue, forKey: "ai.choice") } }
    /// Claude 모델
    @Published public var claudeModel: AssistantModel { didSet { defaults.set(claudeModel.rawValue, forKey: "ai.claudeModel") } }
    /// 문서 글자를 Claude 로 보낸다는 안내를 보고 동의했는지 (처음 한 번)
    @Published public var claudeConsent: Bool { didSet { defaults.set(claudeConsent, forKey: "ai.claudeConsent") } }
    /// Anthropic 약관의 나이 조건(만 18세 이상)을 확인했는지
    @Published public var claudeAdult: Bool { didSet { defaults.set(claudeAdult, forKey: "ai.claudeAdult") } }

    // MARK: 나 (프로필)

    /// 처음 켤 때 설문으로 만든 프로필 (건너뛰었으면 nil). 기기 밖으로 보내지 않는다.
    @Published public var profile: StudyProfile? {
        didSet {
            if let profile, let data = try? JSONEncoder().encode(profile) {
                defaults.set(data, forKey: "profile")
            } else {
                defaults.removeObject(forKey: "profile")
            }
        }
    }
    /// 설문을 한 번 보여 줬는지 — 건너뛰어도 다시 띄우지 않는다 (설정에서 언제든 할 수 있다)
    @Published public var profileAsked: Bool { didSet { defaults.set(profileAsked, forKey: "profile.asked") } }

    /// 시험 일정을 가져온 학교
    @Published public var school: School? {
        didSet {
            if let school, let data = try? JSONEncoder().encode(school) {
                defaults.set(data, forKey: "profile.school")
            } else {
                defaults.removeObject(forKey: "profile.school")
            }
        }
    }
    /// 나이스 교육정보 개방 포털 인증키 (공개 데이터용 무료 키). 비워 두면 빌드할 때 넣은 키를 쓴다.
    @Published public var neisKey: String { didSet { defaults.set(neisKey, forKey: "neis.key") } }

    /// 설문 끝에 사용자가 고른 추천만 적용한다
    public func apply(_ rec: ProfileRecommendation, newPerDay applyNew: Bool, twoButtons applyButtons: Bool) {
        if applyNew { newPerDay = rec.newPerDay }
        if applyButtons { twoButtons = rec.twoButtons }
    }

    // MARK: 안내 수준

    /// 지금 안내 수준. 도움말을 끄면 꼭 필요한 것만, 자동으로 줄이지 않으면 늘 자세히.
    public func guidanceLevel(reviews: Int) -> GuidanceLevel {
        guard coaching else { return .minimal }
        guard guidanceAuto else { return .full }
        return Guidance.level(experience: profile?.experience, reviews: reviews)
    }

    /// '스페이스를 누르세요' 같은 단축키 안내를 보일지
    public func showsKeyHints(reviews: Int) -> Bool {
        coaching && Guidance.showsKeyHints(reviews: reviews, level: guidanceLevel(reviews: reviews))
    }

    // MARK: 공부 계획 (언제, 어디서)

    @Published public var reminderOn: Bool {
        didSet {
            defaults.set(reminderOn, forKey: "plan.reminder")
            Self.onPlanChange?()
        }
    }
    /// 자정부터 몇 분째인지 (21:00 = 1260)
    @Published public var reminderMinutes: Int {
        didSet {
            defaults.set(reminderMinutes, forKey: "plan.minutes")
            Self.onPlanChange?()
        }
    }
    /// 요일 (1 = 일요일 … 7 = 토요일)
    @Published public var reminderDays: Set<Int> {
        didSet {
            defaults.set(Array(reminderDays).sorted(), forKey: "plan.days")
            Self.onPlanChange?()
        }
    }
    /// 어디서 공부할지
    @Published public var studyPlace: String {
        didSet {
            defaults.set(studyPlace, forKey: "plan.place")
            Self.onPlanChange?()
        }
    }

    public init() {
        let d = UserDefaults.standard
        let r = d.double(forKey: "study.retention")
        _retention = Published(initialValue: (0.75...0.97).contains(r) ? r : 0.9)
        _newPerDay = Published(initialValue: d.object(forKey: "study.newPerDay") as? Int ?? 20)
        _dailyGoal = Published(initialValue: d.object(forKey: "study.dailyGoal") as? Int ?? 30)
        _recognizeText = Published(initialValue: d.object(forKey: "import.ocr") as? Bool ?? true)
        let fitted = (d.array(forKey: "study.fsrsParameters") as? [Double]).flatMap { FSRSOptimizer.isValid($0) ? $0 : nil }
        _fsrsParameters = Published(initialValue: fitted)
        _fsrsFit = Published(initialValue: d.data(forKey: "study.fsrsFit").flatMap {
            try? JSONDecoder().decode(FSRSFitRecord.self, from: $0)
        })
        _fsrsAutoFit = Published(initialValue: d.object(forKey: "study.fsrsAutoFit") as? Bool ?? true)
        _loadBalance = Published(initialValue: d.object(forKey: "study.loadBalance") as? Bool ?? true)
        let rest = (d.array(forKey: "study.restDays") as? [Int]) ?? []
        _restDays = Published(initialValue: Set(rest.filter { (1...7).contains($0) }))
        _comeback = Published(initialValue: d.data(forKey: "study.comeback").flatMap {
            try? JSONDecoder().decode(ComebackPlan.self, from: $0)
        })
        Scheduler.parameters = fitted ?? FSRS.defaultParameters

        _typeAnswers = Published(initialValue: d.bool(forKey: "study.typeAnswers"))
        _twoButtons = Published(initialValue: d.bool(forKey: "study.twoButtons"))
        _askConfidence = Published(initialValue: d.bool(forKey: "study.askConfidence"))
        _askPrediction = Published(initialValue: d.object(forKey: "study.askPrediction") as? Bool ?? true)
        _recallFeedback = Published(initialValue: d.object(forKey: "study.recallFeedback") as? Bool ?? true)
        _coverWhileSummarizing = Published(initialValue: d.object(forKey: "study.coverSummary") as? Bool ?? true)
        _coaching = Published(initialValue: d.object(forKey: "study.coaching") as? Bool ?? true)
        _guidanceAuto = Published(initialValue: d.object(forKey: "study.guidanceAuto") as? Bool ?? true)
        _reviewOrder = Published(initialValue: ReviewOrder(rawValue: d.string(forKey: "study.reviewOrder") ?? "") ?? .shuffled)
        _languageReverse = Published(initialValue: d.bool(forKey: "study.languageReverse"))
        _subjectStages = Published(initialValue: d.bool(forKey: "study.subjectStages"))
        _aiChoice = Published(initialValue: AssistantChoice(rawValue: d.string(forKey: "ai.choice") ?? "") ?? .auto)
        _claudeModel = Published(initialValue: AssistantModel(id: d.string(forKey: "ai.claudeModel") ?? ""))
        _claudeConsent = Published(initialValue: d.bool(forKey: "ai.claudeConsent"))
        _claudeAdult = Published(initialValue: d.bool(forKey: "ai.claudeAdult"))

        _profile = Published(initialValue: d.data(forKey: "profile").flatMap {
            try? JSONDecoder().decode(StudyProfile.self, from: $0)
        })
        _profileAsked = Published(initialValue: d.bool(forKey: "profile.asked"))
        _school = Published(initialValue: d.data(forKey: "profile.school").flatMap {
            try? JSONDecoder().decode(School.self, from: $0)
        })
        _neisKey = Published(initialValue: d.string(forKey: "neis.key") ?? "")

        _reminderOn = Published(initialValue: d.bool(forKey: "plan.reminder"))
        _reminderMinutes = Published(initialValue: d.object(forKey: "plan.minutes") as? Int ?? 21 * 60)
        let days = (d.array(forKey: "plan.days") as? [Int]) ?? [2, 3, 4, 5, 6]
        _reminderDays = Published(initialValue: Set(days.filter { (1...7).contains($0) }))
        _studyPlace = Published(initialValue: d.string(forKey: "plan.place") ?? "")
    }

    // MARK: AI 도우미

    /// 지금 설정으로 쓸 도우미. Claude 는 키가 있고, 나이 확인과 동의를 했을 때만 쓴다.
    public func assistant() -> any StudyAssistant {
        let ready = aiChoice == .claude && claudeAdult && claudeConsent
        return AssistantRouter.preferred(choice: ready ? .claude : (aiChoice == .rules ? .rules : .auto),
                                         model: claudeModel, key: ready ? APIKeyStore.load() : nil)
    }

    /// 중·고등학생 프로필이면 Claude 를 켤 때 나이 안내를 더 눈에 띄게 한다
    public var isSchoolStudent: Bool {
        switch profile?.stage {
        case .middle, .highGeneral, .highVocational: return true
        default: return false
        }
    }

    // MARK: 계획 문장

    /// 월요일부터 보여 줄 순서
    public static let weekOrder = [2, 3, 4, 5, 6, 7, 1]

    public static func dayName(_ day: Int) -> String {
        ["일", "월", "화", "수", "목", "금", "토"][(day - 1 + 7) % 7]
    }

    public static func daysLabel(_ days: Set<Int>) -> String {
        if days.count == 7 { return "매일" }
        if days == [2, 3, 4, 5, 6] { return "평일" }
        if days == [1, 7] { return "주말" }
        return weekOrder.filter { days.contains($0) }.map(dayName).joined(separator: "·")
    }

    public var timeLabel: String {
        let date = Calendar.current.date(bySettingHour: reminderMinutes / 60, minute: reminderMinutes % 60,
                                         second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private var place: String { studyPlace.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 홈에 보이는 짧은 계획: "평일 오후 9:00, 내 책상에서" (계획이 없으면 nil)
    public var planSummary: String? {
        guard reminderOn, !reminderDays.isEmpty else { return nil }
        let base = "\(Self.daysLabel(reminderDays)) \(timeLabel)"
        return place.isEmpty ? base : "\(base), \(place)에서"
    }

    /// 설정에서 보여 주는 다짐 문장: "평일 오후 9:00에 내 책상에서 공부할게요"
    public var planSentence: String? {
        guard reminderOn, !reminderDays.isEmpty else { return nil }
        let base = "\(Self.daysLabel(reminderDays)) \(timeLabel)에"
        return place.isEmpty ? "\(base) 공부할게요" : "\(base) \(place)에서 공부할게요"
    }
}
