import Foundation

/// 문서 과목. 과목마다 효과가 확인된 공부법이 달라서 복습 단계와 순서가 달라진다.
/// 과목을 정하지 않은 문서는 기본 복습(떠올리기 → 정답 → 평가)을 그대로 쓴다.
/// 근거는 docs/SUBJECTS.md 에 정리했다.
public enum StudySubject: String, CaseIterable, Identifiable, Codable, Sendable {
    case math, science, korean, language, social, computing, medicine

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .math: return "수학"
        case .science: return "과학"
        case .korean: return "국어"
        case .language: return "외국어"
        case .social: return "사회·역사"
        case .computing: return "컴퓨터 공학"
        case .medicine: return "의학"
        }
    }

    public var symbol: String {
        switch self {
        case .math: return "function"
        case .science: return "atom"
        case .korean: return "text.book.closed"
        case .language: return "character.bubble"
        case .social: return "building.columns"
        case .computing: return "chevron.left.forwardslash.chevron.right"
        case .medicine: return "cross.case"
        }
    }


    /// 어떤 문서에 맞는지 (설정 화면 안내)
    public var examples: String {
        switch self {
        case .math: return "수학, 통계, 물리 계산 문제"
        case .science: return "물리, 화학, 생명과학, 지구과학 개념"
        case .korean: return "비문학, 문학, 문법, 긴 글 읽기"
        case .language: return "영어, 제2외국어 단어와 표현"
        case .social: return "역사, 사회, 경제, 윤리"
        case .computing: return "프로그래밍, 자료구조, 이산수학, 증명"
        case .medicine: return "해부학, 약리학, 병리학, 임상"
        }
    }

    // MARK: 복습 순서

    public var order: SubjectOrder {
        switch self {
        case .math, .science, .computing, .medicine: return .interleaved
        case .korean, .social: return .inOrder
        case .language: return .blockedShuffled
        }
    }

    // MARK: 복습 단계

    /// 문서(글)를 시작할 때 중심 내용·흐름을 먼저 떠올려 쓴다 (자유 회상)
    public var opensWithRecall: Bool { self == .korean || self == .social }

    /// 문서(글)를 마칠 때 시험 문제를 하나 만든다 (질문 생성)
    public var closesWithQuestion: Bool { self == .korean }

    /// 처음에 떠올리기 단계의 제목과 안내
    public func openingPrompt(title: String) -> (title: String, prompt: String) {
        switch self {
        case .social:
            return ("흐름 떠올리기", "‘\(title)’에서 일어난 일이나 개념의 흐름을 보지 말고 순서대로 써 보세요.")
        default:
            return ("글 떠올리기", "‘\(title)’에서 기억나는 중심 내용을 보지 말고 써 보세요.")
        }
    }

    /// 카드 한 장을 복습하는 방식
    public func style(for card: Card) -> ReviewStyle {
        var s = ReviewStyle()
        switch self {
        case .math:
            // 문제 카드(가리개·질문)는 방법 고르기 → 직접 풀기. 공식 빈칸 카드는 그냥 떠올리기.
            if card.kind != .cloze {
                s.plan = true
                s.attempt = true
            }
            s.reflect = Reflect(title: "어디서 막혔나요?",
                                prompt: "막힌 단계나 틀린 이유를 한 줄로 남겨 두면 다음에 이 카드 뒷면에 같이 보여요.",
                                ratings: [.again, .hard])
        case .science:
            s.confidence = true
            s.reflect = Reflect(title: "왜 그런지 한 줄로",
                                prompt: "원리나 이유를 내 말로 써 보세요. 다음에 뒷면에 같이 보여요.",
                                ratings: [.again, .hard])
        case .korean:
            break
        case .language:
            s.input = card.kind == .occlusion || card.variant == .essay || card.variant == .sequence ? .none : .line
        case .social:
            s.reflect = Reflect(title: "왜, 그래서 어떻게?",
                                prompt: "그 일이 왜 일어났는지, 그 결과가 무엇인지 한 줄로 이어 보세요.",
                                ratings: [.again, .hard])
        case .computing:
            switch card.variant {
            case .question:
                s.input = StudySubject.codeLines(card.answer).count >= 3 ? .parsons : .code
            case .cloze:
                s.input = .line
            case .occlusion, .problem, .essay, .sequence:
                break
            }
            s.reflect = Reflect(title: "부분마다 하는 일",
                                prompt: "코드나 증명을 몇 덩어리로 나눠 각 부분이 하는 일(하위 목표)을 한 줄씩 적어 보세요.",
                                ratings: [.again, .hard])
        case .medicine:
            s.reflect = Reflect(title: "기전으로 설명해 보기",
                                prompt: "왜 그런지 기전이나 원인을 한두 줄로 설명해 보세요. 다음에 뒷면에 같이 보여요.",
                                ratings: [.again, .hard])
        }
        return s
    }

    /// 줄 맞추기(Parsons)에 쓰는 줄 — 빈 줄은 빼고 들여쓰기는 남긴다
    public static func codeLines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { line -> String in
                var l = line
                while let last = l.last, last.isWhitespace { l.removeLast() }
                return l
            }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: 안내 문구

    /// 복습 단계 (설정 화면, 복습 화면 도움말)
    public var steps: [String] {
        switch self {
        case .math:
            return ["어떤 개념·방법을 쓸지 먼저 정하기", "종이나 필기 페이지에 직접 풀기", "풀이와 비교하기",
                    "막혔으면 어디서 막혔는지 한 줄 남기기"]
        case .science:
            return ["떠올리기", "얼마나 확신하는지 고르며 정답 보기",
                    "틀렸으면 원리를 한 줄로. 확신했는데 틀렸으면 잘못 알던 생각을 적기"]
        case .korean:
            return ["글을 시작할 때 중심 내용을 떠올려 쓰고 내 정리와 비교하기", "글 순서대로 카드 풀기",
                    "글을 마칠 때 시험 문제 하나 만들기 (카드가 돼요)"]
        case .language:
            return ["답을 철자까지 직접 써 보기", "발음 듣기",
                    "필요하면 뒤집어서 뜻 보고 낱말 떠올리기"]
        case .social:
            return ["단원을 시작할 때 흐름을 떠올려 쓰기", "시간 순서(문서 순서)대로 카드 풀기",
                    "틀렸으면 왜, 그래서 어떻게 됐는지 한 줄로 잇기"]
        case .computing:
            return ["코드는 줄 순서 맞추기 또는 직접 써 보기", "정답 코드와 나란히 비교하기",
                    "틀렸으면 부분마다 하는 일(하위 목표)을 한 줄씩"]
        case .medicine:
            return ["빠르게 떠올리기", "틀렸으면 기전으로 설명해 보기", "그림 카드는 다른 이름표까지 가리고 하나씩"]
        }
    }

    /// 근거 요약 (자세한 건 docs/SUBJECTS.md)
    public var evidence: String {
        switch self {
        case .math:
            return "섞어서 연습한 반이 한 달 뒤 시험에서 61% 대 38% (Rohrer 외, 2019). 풀이 예제로 공부하기 g = 0.48 (Barbieri 외, 2023). 먼저 풀어 보고 배우면 개념 이해가 깊어져요 (Sinha & Kapur, 2021)."
        case .science:
            return "과학 수업 쪽지시험이 단원 시험 성적을 13~25% 올렸어요 (McDaniel 외, 2011). 확신했던 오답은 정답을 보면 오히려 잘 고쳐져요 (Butterfield & Metcalfe, 2001)."
        case .korean:
            return "스스로 질문을 만드는 훈련은 읽기 이해를 올려요. 효과 크기 0.36~0.86 (Rosenshine 외, 1996). 보지 않고 떠올려 쓰기가 개념도 정리보다 나아요 (Karpicke & Blunt, 2011)."
        case .language:
            return "간격을 두고 반복하면 외국어 학습에 도움이 돼요 (Kim & Webb, 2022, 연구 37개). 낱말은 다른 것과 섞기보다 모아서 보는 편이 나아요 (Brunmair & Richter, 2019)."
        case .social:
            return "사회 수업 쪽지시험이 단원 시험과 학기말 시험을 올렸어요 (Roediger 외, 2011). '왜?'를 묻는 정교화 질문은 중간 정도 효과 (Dunlosky 외, 2013)."
        case .computing:
            return "줄 순서 맞추기는 직접 쓰기만큼 배우고 더 빨라요 (Ericson 외, 2017). 하위 목표로 나누면 성적과 이수율이 올라요 (Margulieux 외). 증명 자기 설명 훈련 d = 0.95 (Hodds 외, 2014)."
        case .medicine:
            return "반복 시험이 6개월 뒤 39% 대 26% (Larsen 외, 2009). 섞어서 연습한 심전도 판독 46% 대 30% (Hatala 외, 2003). 자기 설명은 낯선 주제의 진단을 높여요 (Chamberland 외, 2011)."
        }
    }
}

public enum SubjectOrder: Sendable {
    /// 다른 문서·단원 카드와 섞고, 같은 문서·페이지 카드가 연달아 나오지 않게 (교차 학습)
    case interleaved
    /// 문서별로 모아 위에서부터 순서대로 (글의 흐름, 시간 순서)
    case inOrder
    /// 문서별로 모으되 그 안에서는 섞기 (낱말은 섞지 않는 게 낫고, 순서를 외우지 않게)
    case blockedShuffled

    public var label: String {
        switch self {
        case .interleaved: return "다른 문서·단원 카드와 섞어서"
        case .inOrder: return "문서별로, 위에서부터 순서대로"
        case .blockedShuffled: return "문서별로 모아서, 그 안에서는 섞어서"
        }
    }
}

/// 정답을 보기 전에 답을 어떻게 내 보는지
public enum AnswerInput: Equatable, Sendable {
    case none
    /// 한 줄로 써 보기
    case line
    /// 여러 줄 코드로 써 보기
    case code
    /// 섞인 줄을 순서대로 맞추기 (Parsons 문제)
    case parsons
    /// 서술형: 여러 줄 글로 쓰고 채점 기준과 비교
    case essay
}

/// 평가한 다음 설명을 남기는 단계
public struct Reflect: Equatable, Sendable {
    public let title: String
    public let prompt: String
    /// 이 평가를 골랐을 때만 묻는다
    public let ratings: Set<Rating>

    public init(title: String, prompt: String, ratings: Set<Rating>) {
        self.title = title
        self.prompt = prompt
        self.ratings = ratings
    }
}

/// 카드 한 장의 복습 방식
public struct ReviewStyle: Equatable, Sendable {
    /// 어떤 개념·방법을 쓸지 먼저 정하기 (수학)
    public var plan = false
    /// 종이나 필기 페이지에 직접 풀어 보기 (수학)
    public var attempt = false
    public var input: AnswerInput = .none
    /// 확신도를 고르면서 정답 보기 (과학)
    public var confidence = false
    public var reflect: Reflect? = nil

    public init() {}
}

/// 정답을 보기 전에 고르는 확신도
public enum Confidence: Int, Codable, Sendable, CaseIterable {
    case sure = 1, maybe, unsure

    public var label: String {
        switch self {
        case .sure: return "확실해요"
        case .maybe: return "아마도"
        case .unsure: return "모르겠어요"
        }
    }
}
