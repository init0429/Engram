import Foundation
import SwiftUI

/// 직접 해 보며 배우는 튜토리얼 — 설명을 읽는 대신 연습용 PDF 위에서 7가지 동작을 한 번씩 해 본다.
/// 각 단계는 실제 동작이 일어났을 때 자동으로 체크된다.
enum TutorialStep: Int, CaseIterable, Identifiable {
    case highlight, recall, occlusion, question, pen, summary, review

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .highlight: return "형광펜 칠하기"
        case .recall: return "가리고 떠올리기"
        case .occlusion: return "그림 가리기"
        case .question: return "질문 남기기"
        case .pen: return "펜으로 쓰기"
        case .summary: return "내 말로 한 줄"
        case .review: return "복습해 보기"
        }
    }

    var detail: String {
        switch self {
        case .highlight:
            return "H를 누르고 1번(핵심) 색으로 1쪽 노란 상자 안 문장을 드래그해 보세요. 칠하자마자 빈칸 카드가 생겨요."
        case .recall:
            return "R을 누르면 칠한 곳이 가려져요. 뭐였는지 먼저 떠올려 보고 눌러서 확인한 다음, 아래에서 떠올랐는지 골라 보세요. 고른 건 복습 기록이 돼요. ⇧R은 한꺼번에 다시 가려요."
        case .occlusion:
            return "O를 누르고 2쪽 그림에서 이름표 하나를 드래그해서 덮어 보세요. 그림이나 수식, 표는 이렇게 카드로 만들면 돼요."
        case .question:
            return "Q를 누르고 아무 데나 클릭해서 질문 하나랑 내 답을 적어 보세요."
        case .pen:
            return "P를 누르고 3쪽 모눈 칸에 아무거나 써 보세요. 색이랑 굵기는 위쪽 팔레트에서 바꾸거나 1~6, [ ], M 키로 바꿔요."
        case .summary:
            return "오른쪽 패널(⌥⌘I)의 '내 말로 한 줄' 칸을 누르면 페이지가 덮여요. 방금 배운 걸 떠올려서 한 문장으로 쓰고 '다 썼어요'를 누르면, 칠한 것과 비교해 볼 수 있어요."
        case .review:
            return "연습 복습을 열고 답을 먼저 떠올린 다음 스페이스를 누르세요. 그리고 얼마나 잘 기억났는지 1~4로 고르면 돼요. 연습 카드는 실제 복습에 섞이지 않아요."
        }
    }

    var keys: [String] {
        switch self {
        case .highlight: return ["H", "1"]
        case .recall: return ["R"]
        case .occlusion: return ["O"]
        case .question: return ["Q"]
        case .pen: return ["P", "1~6", "[ ]", "M"]
        case .summary: return ["⌥⌘I"]
        case .review: return ["⌘⇧R", "Space", "1~4"]
        }
    }

    var symbol: String {
        switch self {
        case .highlight: return "highlighter"
        case .recall: return "eye.slash"
        case .occlusion: return "rectangle.dashed"
        case .question: return "questionmark.bubble"
        case .pen: return "pencil.tip"
        case .summary: return "text.quote"
        case .review: return "rectangle.stack"
        }
    }
}

final class Tutorial: ObservableObject {
    static let shared = Tutorial()

    private let defaults = UserDefaults.standard

    @Published private(set) var active: Bool
    @Published private(set) var done: Set<Int>

    init() {
        let d = UserDefaults.standard
        _active = Published(initialValue: d.bool(forKey: "tutorial.active"))
        _done = Published(initialValue: Set(d.array(forKey: "tutorial.done") as? [Int] ?? []))
    }

    /// 환영 화면을 이미 봤는지
    var hasOnboarded: Bool {
        get { defaults.bool(forKey: "onboarded") }
        set { defaults.set(newValue, forKey: "onboarded") }
    }

    var current: TutorialStep? {
        TutorialStep.allCases.first { !done.contains($0.rawValue) }
    }

    var isFinished: Bool { current == nil }

    func isDone(_ step: TutorialStep) -> Bool { done.contains(step.rawValue) }

    func begin() {
        done = []
        active = true
        persist()
    }

    func complete(_ step: TutorialStep) {
        guard active, !done.contains(step.rawValue) else { return }
        done.insert(step.rawValue)
        persist()
    }

    func end() {
        active = false
        persist()
    }

    private func persist() {
        defaults.set(active, forKey: "tutorial.active")
        defaults.set(Array(done), forKey: "tutorial.done")
    }
}
