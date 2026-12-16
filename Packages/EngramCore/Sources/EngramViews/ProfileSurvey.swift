import EngramCore
import EngramLibrary
import SwiftUI

/// 처음 켤 때(또는 설정에서) 나를 알려 주는 설문. 6문항 이내, 언제든 건너뛸 수 있다.
/// 끝에서 추천 설정을 보여 주고, 사용자가 고른 것만 적용한다.
public struct ProfileSurveySheet: View {
    /// 설정에서 다시 할 때는 지금 프로필로 시작한다
    let initial: StudyProfile?
    let onDone: () -> Void

    @ObservedObject private var study = StudySettings.shared

    private enum Page: Int, CaseIterable { case stage, goals, field, habit, folders, result }

    @State private var page: Page = .stage
    @State private var stage: StudyProfile.Stage?
    @State private var grade: Int?
    @State private var goals: Set<StudyProfile.Goal> = []
    @State private var goalsTouched = false
    @State private var field: VocationalField?
    @State private var experience: StudyProfile.Experience = .beginner
    @State private var minutes = 30
    @State private var applyNewPerDay = true
    @State private var applyButtons = true
    @State private var applyStages = false
    /// 만들 폴더 이름 (과정이 바뀌면 기본값으로 다시 고른다)
    @State private var chosenFolders: Set<String> = []
    @State private var chosenFor: [String] = []

    public init(initial: StudyProfile? = nil, onDone: @escaping () -> Void) {
        self.initial = initial
        self.onDone = onDone
        if let p = initial {
            _stage = State(initialValue: p.stage)
            _grade = State(initialValue: p.grade)
            _goals = State(initialValue: p.goals)
            _goalsTouched = State(initialValue: true)
            _field = State(initialValue: p.field)
            _experience = State(initialValue: p.experience)
            _minutes = State(initialValue: p.minutesPerDay)
        }
    }

    /// 이 사람에게 묻는 쪽들 (전공 분야는 특성화고·마이스터고만, 폴더는 맞는 과정이 있을 때만)
    private var pages: [Page] {
        Page.allCases.filter {
            switch $0 {
            case .field: return stage?.asksField == true
            case .folders: return !presets.isEmpty
            default: return true
            }
        }
    }

    private var presets: [StudyPreset] {
        profile.map(StudyPreset.recommended(for:)) ?? []
    }

    private var existingFolderNames: Set<String> {
        Set(Store.shared.folders.map { StudyPreset.normalized($0.name) })
    }

    private var foldersToCreate: [StudyPreset.FolderPlan] {
        StudyPreset.foldersToCreate(from: presets, chosen: chosenFolders, existing: Store.shared.folders.map(\.name))
    }

    private var profile: StudyProfile? {
        guard let stage else { return nil }
        return StudyProfile(stage: stage, grade: grade, goals: goals, field: field, experience: experience,
                            minutesPerDay: minutes, createdAt: initial?.createdAt ?? Date())
    }

    private var canGoOn: Bool {
        switch page {
        case .stage: return stage != nil
        case .goals: return !goals.isEmpty && (stage?.grades == nil || grade != nil)
        case .field: return field != nil
        case .habit, .folders, .result: return true
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case .stage: stagePage
                case .goals: goalsPage
                case .field: fieldPage
                case .habit: habitPage
                case .folders: foldersPage
                case .result: resultPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(page)

            Divider()
            HStack {
                HStack(spacing: 6) {
                    ForEach(pages, id: \.self) { p in
                        Circle()
                            .fill(p == page ? Color.accentColor : Color.primary.opacity(0.15))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if page == .stage {
                    Button(initial == nil ? "건너뛰기" : "취소", action: skip)
                        .buttonStyle(.borderless)
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("이전") { move(-1) }
                        .keyboardShortcut(.cancelAction)
                }
                if page == .result {
                    Button("적용", action: finish)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("다음") { move(1) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canGoOn)
                }
            }
            .padding(18)
        }
        .frame(width: 600, height: 470)
        .clipped()
    }

    // MARK: 쪽

    private var stagePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("지금 어떤 공부를 하고 있나요?",
                    "알려 주면 하루 카드 수와 안내를 맞춰 드려요. 나중에 설정에서 언제든 바꿀 수 있어요.")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(StudyProfile.Stage.allCases) { s in
                    ChoiceTile(symbol: s.symbol, title: s.label, selected: stage == s) {
                        choose(stage: s)
                    }
                }
            }
        }
    }

    private var goalsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let range = stage?.grades {
                VStack(alignment: .leading, spacing: 8) {
                    Text("몇 학년이에요?").font(.title3.bold())
                    HStack(spacing: 8) {
                        ForEach(Array(range), id: \.self) { g in
                            Chip(title: "\(g)학년", selected: grade == g) {
                                grade = g
                                if !goalsTouched, let stage {
                                    goals = StudyProfile.defaultGoals(stage: stage, grade: g)
                                }
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("무엇을 준비하나요?").font(.title3.bold())
                Text("여러 개 골라도 돼요.").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(StudyProfile.Goal.allCases) { g in
                        Chip(title: g.label, selected: goals.contains(g)) {
                            goalsTouched = true
                            if goals.contains(g) { goals.remove(g) } else { goals.insert(g) }
                        }
                    }
                }
            }
        }
    }

    private var fieldPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("전공 분야는요?", "분야에 맞는 자격증 시험 준비를 같이 챙길 수 있어요.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(VocationalField.allCases) { f in
                    Chip(title: f.label, selected: field == f, wide: true) { field = f }
                }
            }
        }
    }

    private var habitPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("간격 복습을 써 본 적 있나요?").font(.title3.bold())
                Text("까먹을 때쯤 카드를 다시 보여 주는 공부법이에요.").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(StudyProfile.Experience.allCases) { e in
                        Chip(title: e.label, selected: experience == e) { experience = e }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("하루에 복습할 시간은 얼마나 돼요?").font(.title3.bold())
                Text("읽고 칠하는 시간 말고, 카드를 떠올리는 시간이에요.").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(StudyProfile.minuteChoices, id: \.self) { m in
                        Chip(title: "\(m)분", selected: minutes == m) { minutes = m }
                    }
                }
            }
        }
    }

    private var foldersPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("이 폴더로 시작할까요?",
                    "과목마다 폴더를 만들어 둘게요. 고른 것만 만들고, 이름은 나중에 바꿀 수 있어요.")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(presets) { preset in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(preset.title).font(.headline)
                            Text(preset.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(Array(preset.rows.enumerated()), id: \.offset) { _, row in
                                if let group = row.group {
                                    HStack(spacing: 8) {
                                        Text(group)
                                            .frame(width: 190, alignment: .leading)
                                        ForEach(row.folders) { f in
                                            folderChip(f, title: f.shortName)
                                                .frame(width: 110)
                                        }
                                    }
                                } else {
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                                              alignment: .leading, spacing: 8) {
                                        ForEach(row.folders) { f in
                                            folderChip(f, title: f.name)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .onAppear(perform: chooseDefaultFolders)
    }

    private func folderChip(_ f: StudyPreset.FolderPlan, title: String) -> some View {
        let exists = existingFolderNames.contains(StudyPreset.normalized(f.name))
        return Chip(title: exists ? "\(title) (있음)" : title,
                    selected: !exists && chosenFolders.contains(f.name), wide: true) {
            if chosenFolders.contains(f.name) { chosenFolders.remove(f.name) } else { chosenFolders.insert(f.name) }
        }
        .disabled(exists)
        .help(f.subject.map { "과목: \($0.label)" } ?? "")
    }

    /// 과정이 바뀌었을 때만 기본값으로 다시 고른다 (이전으로 갔다 와도 고른 것을 지키게)
    private func chooseDefaultFolders() {
        let ids = presets.map(\.id)
        guard ids != chosenFor else { return }
        chosenFor = ids
        chosenFolders = Set(presets.flatMap(\.folders).filter(\.defaultOn).map(\.name))
    }

    private var resultPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("이렇게 맞춰 둘게요", profile?.summary ?? "")
            if let profile {
                let rec = ProfileRecommendation(profile)
                VStack(alignment: .leading, spacing: 12) {
                    if rec.newPerDay != study.newPerDay {
                        RecommendRow(isOn: $applyNewPerDay,
                                     title: "하루 새 카드 \(rec.newPerDay)장 (지금 \(newPerDayLabel))",
                                     detail: "하루 \(profile.minutesPerDay)분이면 새 카드와, 그 카드가 쌓여서 생기는 복습까지 이만큼이 들어가요. 복습이 밀리지 않게 하는 게 먼저예요.")
                    }
                    if rec.twoButtons != study.twoButtons {
                        RecommendRow(isOn: $applyButtons,
                                     title: rec.twoButtons ? "평가 버튼 두 개 (다시 / 알았어요)" : "평가 버튼 네 개 (다시 / 어려움 / 보통 / 쉬움)",
                                     detail: rec.twoButtons
                                        ? "처음에는 '어려움'과 '쉬움'을 고를 기준이 없어요. 기억났는지만 고르면 돼요."
                                        : "익숙하다면 네 단계로 고를수록 일정이 더 잘 맞아요.")
                    }
                    let create = foldersToCreate
                    if !create.isEmpty {
                        Label("폴더 \(create.count)개 만들기: \(create.prefix(4).map(\.name).joined(separator: ", "))\(create.count > 4 ? " 외 \(create.count - 4)개" : "")",
                              systemImage: "folder.badge.plus")
                            .fixedSize(horizontal: false, vertical: true)
                        if !study.subjectStages, create.contains(where: { $0.subject != nil }) {
                            RecommendRow(isOn: $applyStages,
                                         title: "과목별 복습 단계 켜기",
                                         detail: "수학은 섞어서 풀고, 과학은 확신도를 고르는 것처럼 과목에 맞는 순서로 복습해요. 처음이라면 꺼 두고 익숙해진 뒤에 켜도 돼요.")
                        }
                    }
                    if rec.newPerDay == study.newPerDay && rec.twoButtons == study.twoButtons && create.isEmpty {
                        Label("지금 설정이 이미 잘 맞아요.", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            }
            Text("프로필은 이 맥에만 저장돼요. 설정 › 나에서 고치거나 지울 수 있어요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var newPerDayLabel: String {
        study.newPerDay == 0 ? "제한 없음" : "\(study.newPerDay)장"
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title2.bold())
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 동작

    private func choose(stage s: StudyProfile.Stage) {
        guard stage != s else { return }
        stage = s
        grade = nil
        if !s.asksField { field = nil }
        goalsTouched = false
        goals = StudyProfile.defaultGoals(stage: s, grade: nil)
    }

    private func move(_ step: Int) {
        guard let i = pages.firstIndex(of: page) else { return }
        let next = pages[max(0, min(pages.count - 1, i + step))]
        withAnimation(.easeOut(duration: 0.22)) { page = next }
    }

    private func skip() {
        study.profileAsked = true
        onDone()
    }

    private func finish() {
        guard let profile else { return skip() }
        let rec = ProfileRecommendation(profile)
        study.apply(rec, newPerDay: applyNewPerDay && rec.newPerDay != study.newPerDay,
                    twoButtons: applyButtons && rec.twoButtons != study.twoButtons)
        createFolders()
        study.profile = profile
        study.profileAsked = true
        onDone()
    }
}

extension ProfileSurveySheet {
    /// 고른 폴더를 만들고 과목을 연결한다
    fileprivate func createFolders() {
        let store = Store.shared
        let create = foldersToCreate
        guard !create.isEmpty else { return }
        var color = store.folders.count
        for plan in create {
            let folder = store.addFolder(name: plan.name, colorIndex: color, examDate: nil)
            color += 1
            if let subject = plan.subject {
                store.updateFolder(folder.id) { $0.subject = subject.rawValue }
            }
        }
        if applyStages, create.contains(where: { $0.subject != nil }) { study.subjectStages = true }
    }
}

// MARK: - 조각

private struct ChoiceTile: View {
    let symbol: String
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(selected ? Color.white : Color.accentColor)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(selected ? Color.accentColor : Color.accentColor.opacity(0.12)))
                Text(title)
                    .font(.body.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(selected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Chip: View {
    let title: String
    let selected: Bool
    var wide = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                Text(title)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: wide ? .infinity : nil)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct RecommendRow: View {
    @Binding var isOn: Bool
    let title: String
    let detail: String

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .checkboxStyle()
    }
}
