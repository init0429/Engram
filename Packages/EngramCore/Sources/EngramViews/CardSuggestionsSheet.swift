import EngramCore
import EngramLibrary
import SwiftUI

/// 카드 후보 창이 쓰는 리더 상태. 맥 ReaderController 와 iPad PadReaderModel 이 따른다.
public protocol CardCandidateSource: ObservableObject {
    var suggestions: [CardSuggestion]? { get }
    var suggestionsLoading: Bool { get }
    var suggestionPicks: Set<String> { get set }
    var aiCandidates: [AssistantCandidate]? { get }
    var aiLoading: Bool { get }
    var aiProgress: Double { get }
    var aiNote: String? { get }
    var aiError: String? { get }
    var aiPicks: Set<String> { get set }

    @discardableResult func addSuggestedCards(_ picks: [CardSuggestion]) -> Int
    @discardableResult func addAssistantCards(_ picks: [AssistantCandidate]) -> Int
    func findWithAssistant()
    func cancelAssistant()
    func assistantEstimate() -> AssistantCost.Estimate?
    /// 창을 닫고 그 쪽으로 간다
    func show(page: Int)
}

// MARK: - 위쪽 알림

public struct CardSuggestionBanner: View {
    let count: Int
    let onOpen: () -> Void
    let onDismiss: () -> Void

    public init(count: Int, onOpen: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.count = count
        self.onOpen = onOpen
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.badge.star")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("이 문서에서 용어·정의 \(count)개를 찾았어요").font(.callout.weight(.semibold))
                Text("빈칸 카드로 만들 것만 골라요. 고르지 않으면 아무것도 만들지 않아요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("골라서 카드 만들기", action: onOpen)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("닫기 (더 보기 메뉴의 '카드 후보 보기'에서 언제든 열 수 있어요)")
            .accessibilityLabel("카드 후보 알림 닫기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }
}

// MARK: - 고르는 창

public struct CardSuggestionsSheet<Source: CardCandidateSource>: View {
    enum Tab: Hashable { case rules, ai }

    @ObservedObject var controller: Source
    /// 설정의 AI 쪽을 연다 (앱마다 다르다)
    let openSettings: () -> Void

    public init(controller: Source, openSettings: @escaping () -> Void) {
        self.controller = controller
        self.openSettings = openSettings
    }
    @ObservedObject private var study = StudySettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .rules

    private var items: [CardSuggestion] { controller.suggestions ?? [] }
    private var picked: [CardSuggestion] { items.filter { controller.suggestionPicks.contains($0.id) } }
    private var aiItems: [AssistantCandidate] { controller.aiCandidates ?? [] }
    private var aiPicked: [AssistantCandidate] { aiItems.filter { controller.aiPicks.contains($0.id) } }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch tab {
            case .rules: content
            case .ai: aiContent
            }
            Divider()
            footer
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 420, idealHeight: 560)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("카드 후보").font(.title3.bold())
                Spacer()
                Picker("", selection: $tab) {
                    Text("규칙으로 찾은 것").tag(Tab.rules)
                    Text("AI 후보").tag(Tab.ai)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Text(tab == .rules
                 ? "정의 문장과 굵은 글씨에서 찾은 용어예요. 고른 것만 직접 칠한 것처럼 형광펜과 빈칸 카드가 돼요."
                 : "AI가 정의 문장 모양이 아닌 설명에서도 빈칸과 응용 질문을 찾아요. 후보마다 근거가 된 원문 쪽과 문장을 달아요. 고른 것만 카드가 돼요.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    @ViewBuilder
    private var content: some View {
        if controller.suggestionsLoading || controller.suggestions == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text("문서를 읽는 중…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("찾은 후보가 없어요").font(.headline)
                Text("'…란', '…을 말한다', '… is defined as' 같은 정의 문장이나 굵은 글씨가 있으면 찾아요.\n필요한 곳은 직접 칠하거나 'AI 후보'에서 더 찾아볼 수 있어요.")
                    .multilineTextAlignment(.center)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(pages, id: \.self) { page in
                    Section {
                        ForEach(items.filter { $0.page == page }) { item in
                            row(item)
                        }
                    } header: {
                        pageHeader(page)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func pageHeader(_ page: Int) -> some View {
        HStack {
            Text("\(page + 1)쪽")
            Spacer()
            Button("이 쪽 보기") { show(page) }
                .linkButtonStyle()
                .font(.caption)
                .help("창을 닫고 이 쪽으로 가요. 고른 것은 그대로 남아요.")
        }
    }

    private var pages: [Int] {
        Array(Set(items.map(\.page))).sorted()
    }

    private func row(_ item: CardSuggestion) -> some View {
        let on = Binding(
            get: { controller.suggestionPicks.contains(item.id) },
            set: { picked in
                if picked { controller.suggestionPicks.insert(item.id) } else { controller.suggestionPicks.remove(item.id) }
            }
        )
        return Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.term).font(.body.weight(.semibold))
                    Label(item.kind.label, systemImage: item.mark.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(item.mark.color.opacity(0.35), in: Capsule())
                }
                Text(item.front)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
        .checkboxStyle()
    }

    // MARK: AI

    @ViewBuilder
    private var aiContent: some View {
        if controller.aiLoading {
            VStack(spacing: 10) {
                ProgressView(value: controller.aiProgress)
                    .frame(width: 220)
                Text("\(study.assistantLabel)로 문서를 읽는 중…").foregroundStyle(.secondary)
                Button("그만두기") { controller.cancelAssistant() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if controller.aiCandidates == nil {
            aiStart
        } else {
            VStack(spacing: 0) {
                if let note = controller.aiNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if aiItems.isEmpty {
                    VStack(spacing: 8) {
                        Text("새로 찾은 후보가 없어요").font(.headline)
                        Button("다시 찾기") { controller.findWithAssistant() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(aiPages, id: \.self) { page in
                            Section {
                                ForEach(aiItems.filter { $0.page == page }) { aiRow($0) }
                            } header: {
                                pageHeader(page)
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
        }
    }

    private var aiStart: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)
            Text("\(study.assistantLabel)로 후보 찾기").font(.headline)
            if study.aiChoice == .claude, study.claudeBlocker == nil, let estimate = controller.assistantEstimate() {
                Text("이 문서를 \(estimate.calls)번에 나눠 보내요. 예상 비용 약 \(AssistantCost.label(estimate.dollars)) (\(study.claudeModel.label))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if study.aiChoice != .claude {
                Text(OnDeviceStatus.current.isAvailable ? "문서가 기기 밖으로 나가지 않아요." : OnDeviceStatus.current.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let error = controller.aiError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("찾기") { controller.findWithAssistant() }
                    .buttonStyle(.borderedProminent)
                    .disabled(study.claudeBlocker != nil)
                Button("설정 › AI…") { openAISettings() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var aiPages: [Int] {
        Array(Set(aiItems.map(\.page))).sorted()
    }

    private func aiRow(_ item: AssistantCandidate) -> some View {
        let on = Binding(
            get: { controller.aiPicks.contains(item.id) },
            set: { picked in
                if picked { controller.aiPicks.insert(item.id) } else { controller.aiPicks.remove(item.id) }
            }
        )
        return Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.kind == .cloze ? item.term : item.question)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.kind.label)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                if item.kind == .question {
                    Text("답: " + item.answer)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(item.front)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label("\(item.page + 1)쪽 · “\(item.quote)”", systemImage: "quote.opening")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 2)
        }
        .checkboxStyle()
    }

    private func openAISettings() {
        openSettings()
    }

    // MARK: 아래

    private var footer: some View {
        HStack {
            switch tab {
            case .rules:
                if !items.isEmpty {
                    Button(picked.count == items.count ? "모두 해제" : "모두 고르기") {
                        if picked.count == items.count {
                            controller.suggestionPicks.removeAll()
                        } else {
                            controller.suggestionPicks = Set(items.map(\.id))
                        }
                    }
                }
            case .ai:
                if !aiItems.isEmpty {
                    Button(aiPicked.count == aiItems.count ? "모두 해제" : "모두 고르기") {
                        if aiPicked.count == aiItems.count {
                            controller.aiPicks.removeAll()
                        } else {
                            controller.aiPicks = Set(aiItems.map(\.id))
                        }
                    }
                }
            }
            Spacer()
            Button("닫기") { dismiss() }
                .keyboardShortcut(.cancelAction)
            makeButton
        }
        .padding(14)
    }

    @ViewBuilder
    private var makeButton: some View {
        switch tab {
        case .rules:
            Button(picked.isEmpty ? "카드 만들기" : "고른 \(picked.count)개로 카드 만들기") {
                let chosen = picked
                dismiss()
                controller.addSuggestedCards(chosen)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(picked.isEmpty)
        case .ai:
            Button(aiPicked.isEmpty ? "카드 만들기" : "고른 \(aiPicked.count)개로 카드 만들기") {
                let chosen = aiPicked
                dismiss()
                controller.addAssistantCards(chosen)
            }
            .keyboardShortcut(.defaultAction)
            .disabled(aiPicked.isEmpty)
        }
    }

    private func show(_ page: Int) {
        dismiss()
        controller.show(page: page)
    }
}

