import AppKit
import SwiftUI
import UserNotifications

/// ⌘, 설정 창
struct SettingsView: View {
    @ObservedObject private var study = StudySettings.shared
    @ObservedObject private var pen = PenSettings.shared
    /// 다른 화면에서 특정 탭으로 열 수 있게 (AppState.openSettings(tab:))
    @AppStorage("settingsTab") private var tab = "study"
    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var editingProfile = false
    @State private var importingExams = false

    var body: some View {
        TabView(selection: $tab) {
            profileTab
                .tabItem { Label("나", systemImage: "person.crop.circle") }
                .tag("profile")
            studyTab
                .tabItem { Label("복습", systemImage: "rectangle.stack") }
                .tag("study")
            subjectsTab
                .tabItem { Label("과목", systemImage: "graduationcap") }
                .tag("subjects")
            planTab
                .tabItem { Label("계획", systemImage: "calendar.badge.clock") }
                .tag("plan")
            AssistantSettingsTab(study: study)
                .tabItem { Label("AI", systemImage: "sparkles") }
                .tag("ai")
            writingTab
                .tabItem { Label("필기", systemImage: "pencil.tip") }
                .tag("writing")
            filesTab
                .tabItem { Label("파일", systemImage: "doc.on.doc") }
                .tag("files")
            dataTab
                .tabItem { Label("데이터", systemImage: "externaldrive") }
                .tag("data")
        }
        .frame(width: 540, height: 560)
        .padding(.vertical, 8)
    }

    // MARK: 나

    private var profileTab: some View {
        Form {
            Section {
                if let p = study.profile {
                    LabeledContent("지금 나", value: p.stage.label)
                    if let g = p.grade { LabeledContent("학년", value: "\(g)학년") }
                    if let f = p.field { LabeledContent("전공 분야", value: f.label) }
                    LabeledContent("준비하는 것",
                                   value: StudyProfile.Goal.allCases.filter { p.goals.contains($0) }.map(\.label)
                                    .joined(separator: ", "))
                    LabeledContent("간격 복습", value: p.experience.label)
                    LabeledContent("하루 복습 시간", value: "\(p.minutesPerDay)분")
                } else {
                    Text("아직 알려 주지 않았어요. 알려 주면 하루 새 카드 수와 평가 방식을 맞춰 드려요.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(study.profile == nil ? "알려 주기…" : "다시 고르기…") { editingProfile = true }
                    if study.profile != nil {
                        Button("지우기", role: .destructive) { study.profile = nil }
                    }
                }
            } footer: {
                Text("프로필은 이 맥에만 저장되고 밖으로 보내지 않아요. 다시 고르면 추천 설정을 한 번 더 보여 드려요. 적용할지는 직접 골라요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                if let school = study.school {
                    LabeledContent("학교", value: school.name)
                }
                Button(study.school == nil ? "학교 시험 일정 가져오기…" : "시험 일정 다시 가져오기…") { importingExams = true }
                SecureField("나이스 인증키 (선택)", text: $study.neisKey, prompt: Text("비워 두면 키 없이 찾아요"))
                if study.school != nil {
                    Button("학교 잊기", role: .destructive) { study.school = nil }
                }
            } header: {
                Text("시험 일정")
            } footer: {
                Text("나이스 교육정보 개방 포털의 학사일정에서 중간·기말고사를 찾아 폴더 D-day로 넣어요. 한 해 일정을 다 받으려면 포털에서 무료 인증키를 받아 넣어야 해요. 보내는 것은 학교 이름·코드와 날짜뿐이에요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $editingProfile) {
            ProfileSurveySheet(initial: study.profile) { editingProfile = false }
        }
        .sheet(isPresented: $importingExams) {
            SchoolExamSheet(mode: .assign)
        }
    }

    // MARK: 복습

    private var studyTab: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("목표 기억률")
                        Spacer()
                        Text(verbatim: "\(Int((study.retention * 100).rounded()))%")
                            .font(.body.monospacedDigit().weight(.semibold))
                    }
                    Slider(value: $study.retention, in: 0.80...0.95, step: 0.01) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("80%").font(.caption)
                    } maximumValueLabel: {
                        Text("95%").font(.caption)
                    }
                    Text(retentionHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("카드가 다시 나왔을 때 기억하고 있을 확률이에요. 높일수록 복습이 잦아져요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            FSRSTuningSection(study: study, tuning: FSRSTuning.shared)

            Section {
                Toggle("날마다 복습 양을 고르게 펴기", isOn: $study.loadBalance)
                LabeledContent("쉬는 요일") {
                    HStack(spacing: 4) {
                        ForEach(StudySettings.weekOrder, id: \.self) { d in
                            Toggle(StudySettings.dayName(d), isOn: Binding(
                                get: { study.restDays.contains(d) },
                                set: { on in
                                    if on { study.restDays.insert(d) } else { study.restDays.remove(d) }
                                }))
                            .toggleStyle(.button)
                            .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("복습 날짜")
            } footer: {
                Text("다음 복습 날을 정할 때, 원래 조금씩 흔들어 주던 범위(며칠) 안에서 복습이 적은 날을 골라요. 쉬는 요일을 고르면 다른 날로 옮길 수 있을 때 그날에는 복습을 잡지 않아요. 며칠 쉬고 돌아와 밀린 복습이 많으면 며칠에 나눠서, 잊었을 것 같은 카드부터 내요.")
            }

            Section {
                Stepper(value: $study.dailyGoal, in: 0...500, step: 5) {
                    HStack {
                        Text("하루 복습 목표")
                        Spacer()
                        Text(study.dailyGoal == 0 ? "없음" : "\(study.dailyGoal)장")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("홈에 오늘 얼마나 했는지 보이고, 공부 기록 달력의 색이 이 목표를 기준으로 칠해져요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Stepper(value: $study.newPerDay, in: 0...200, step: 5) {
                    HStack {
                        Text("하루 새 카드")
                        Spacer()
                        Text(study.newPerDay == 0 ? "제한 없음" : "\(study.newPerDay)장")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("새 카드가 한꺼번에 많이 들어오면 며칠 뒤 복습이 확 늘어나요. 하루에 시작할 개수를 정해 두면 남은 카드는 다음 날로 넘어가요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("카드 순서", selection: $study.reviewOrder) {
                    ForEach(ReviewOrder.allCases) { o in Text(o.label).tag(o) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text(study.subjectStages ? "과목을 정하지 않은 문서" : "카드 순서")
            } footer: {
                Text(study.reviewOrder == .document
                     ? "문서마다 첫 페이지부터, 페이지 안에서는 위에서 아래로 카드를 내요. 문서는 사이드바 순서를 따라요."
                     : "기한이 지난 카드를 먼저 섞어서 내고, 새 카드는 복습 3장마다 1장씩 끼워요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("복습할 때 답을 직접 써 보기", isOn: $study.typeAnswers)
                Toggle("두 버튼으로 평가하기 (다시 / 알았어요)", isOn: $study.twoButtons)
                Toggle("정답을 보기 전에 얼마나 확실한지 고르기", isOn: $study.askConfidence)
                Toggle("읽기를 마칠 때 다음 복습에서 얼마나 떠올릴지 적기", isOn: $study.askPrediction)
                Toggle("가리기 모드에서 떠올렸는지 기록하기", isOn: $study.recallFeedback)
                Toggle("한 줄 정리를 쓸 때 페이지 덮기", isOn: $study.coverWhileSummarizing)
            } header: {
                Text("떠올리기")
            } footer: {
                Text("답을 써 보면 속으로만 떠올릴 때보다 오래 남고, 보면서 정리하면 아는 느낌만 들기 쉬워요. 두 버튼으로 해도 일정은 잘 잡혀요. 확신도를 고르면 확신했는데 틀린 카드의 정답을 크게 보여 주고 그 세션에서 한 번 더 물어요. 읽기를 마칠 때 적은 예상도 나중에 실제 결과와 견줘요. 확신한 만큼 맞혔는지, 예상이 맞았는지는 홈의 공부 통계에서 볼 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("안내", selection: guidanceMode) {
                    Text("복습이 쌓이면 줄이기").tag(0)
                    Text("늘 자세히").tag(1)
                    Text("끄기").tag(2)
                }
                LabeledContent("지금", value: "\(study.guidanceLevel(reviews: reviewCount).label) · 복습 \(reviewCount)번")
            } header: {
                Text("안내")
            } footer: {
                Text("처음에는 복습 단계, 단축키, 칠하기 도움말(빈칸이 너무 길다, 너무 많이 칠했다)을 자세히 보여 줘요. 익숙해지면 이런 안내가 오히려 방해가 돼서 복습이 쌓일수록 줄여요. 프로필에서 간격 복습을 써 봤다고 하면 조금 더 일찍 줄여요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private var reviewCount: Int { Store.shared.reviewLog.count }

    /// 0 자동, 1 늘 자세히, 2 끄기
    private var guidanceMode: Binding<Int> {
        Binding(get: { study.coaching ? (study.guidanceAuto ? 0 : 1) : 2 },
                set: { mode in
                    study.coaching = mode != 2
                    study.guidanceAuto = mode == 0
                })
    }

    // MARK: 과목

    private var subjectsTab: some View {
        Form {
            Section {
                Toggle("과목별 복습 단계 쓰기", isOn: $study.subjectStages)
            } footer: {
                Text(study.subjectStages
                     ? "과목을 정한 문서는 아래 단계로 풀어요. 사이드바에서 문서를 오른쪽 클릭하거나, 문서의 정리 패널, 폴더 고치기에서 과목을 정해요. 과목을 안 정한 문서는 기본 흐름(떠올리기 → 정답 → 평가)으로 풀어요."
                     : "꺼 두면 모든 문서를 기본 흐름(떠올리기 → 정답 → 평가)으로 풀어요. 켜면 문서마다 과목을 정해서, 그 과목에서 효과가 확인된 방법으로 복습할 수 있어요. 예전에 정해 둔 과목은 켜면 그대로 돌아와요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(StudySubject.allCases) { s in
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.examples)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(Array(s.steps.enumerated()), id: \.offset) { i, step in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(i + 1)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .frame(width: 18, height: 18)
                                    .background(Circle().fill(s.color))
                                Text(step)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Label("순서: \(s.order.label)", systemImage: "arrow.up.arrow.down")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(s.evidence)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Label(s.label, systemImage: s.symbol)
                        .foregroundStyle(s.color)
                }
                .opacity(study.subjectStages ? 1 : 0.5)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 계획

    private var planTab: some View {
        Form {
            Section {
                Toggle("정한 시간에 알림 받기", isOn: Binding(
                    get: { study.reminderOn },
                    set: { on in
                        study.reminderOn = on
                        if on { Reminder.requestPermission { _ in refreshNotificationStatus() } }
                    }
                ))
                DatePicker("시간", selection: timeBinding, displayedComponents: .hourAndMinute)
                    .disabled(!study.reminderOn)
                LabeledContent("요일") {
                    HStack(spacing: 4) {
                        ForEach(StudySettings.weekOrder, id: \.self) { day in
                            let on = study.reminderDays.contains(day)
                            Button {
                                toggleDay(day)
                            } label: {
                                Text(StudySettings.dayName(day))
                                    .font(.callout.weight(.semibold))
                                    .frame(width: 30, height: 26)
                                    .background(RoundedRectangle(cornerRadius: 7)
                                        .fill(on ? Color.accentColor : Color.primary.opacity(0.06)))
                                    .foregroundStyle(on ? Color.white : Color.primary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .disabled(!study.reminderOn)
                TextField("어디서", text: $study.studyPlace, prompt: Text("예: 내 책상, 학교 도서관"))
                    .disabled(!study.reminderOn)
            } header: {
                Text("공부 계획")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let sentence = study.planSentence {
                        Text("“\(sentence)”")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    Text("언제, 어디서 할지 미리 정해 두면 실제로 하게 될 가능성이 꽤 높아져요 (Gollwitzer & Sheeran, 2006). 홈에도 이 계획이 보여요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !Reminder.available {
                        Text("알림은 Engram.app으로 실행했을 때만 보낼 수 있어요.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if study.reminderOn && notificationStatus == .denied {
                        HStack {
                            Text("macOS에서 Engram 알림이 꺼져 있어요.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Button("시스템 설정 열기") { Reminder.openSystemSettings() }
                                .controlSize(.small)
                        }
                    }
                }
            }

            Section {
                LabeledContent("연속 기록") {
                    Text("복습이나 떠올리기를 한 날을 세요. 일주일에 하루는 쉬어도 이어져요.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("하루 빠진 건 습관이 자리 잡는 데 거의 영향이 없어요 (Lally 외, 2010). 기록이 끊겨서 그만두는 일이 없도록 하루는 봐줘요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshNotificationStatus)
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: study.reminderMinutes / 60, minute: study.reminderMinutes % 60,
                                      second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                study.reminderMinutes = (c.hour ?? 21) * 60 + (c.minute ?? 0)
            }
        )
    }

    private func toggleDay(_ day: Int) {
        if study.reminderDays.contains(day) {
            study.reminderDays.remove(day)
        } else {
            study.reminderDays.insert(day)
        }
    }

    private func refreshNotificationStatus() {
        Reminder.status { notificationStatus = $0 }
    }

    private var retentionHint: String {
        // 같은 안정도에서 간격은 (R^(1/decay) - 1) 에 비례 (FSRS-6) — 90% 기준 상대 비교
        let decay = FSRS(parameters: Scheduler.parameters).decay
        let base = pow(0.9, 1 / decay) - 1
        let cur = pow(study.retention, 1 / decay) - 1
        let ratio = cur / base
        if abs(ratio - 1) < 0.05 { return "기본값이에요. 대부분 이 정도면 충분해요." }
        if ratio < 1 {
            return String(format: "복습 간격이 기본값(90%%)의 %.1f배로 짧아져요. 시험이 얼마 안 남았을 때 써 보세요.", ratio)
        }
        return String(format: "복습 간격이 기본값(90%%)의 %.1f배로 길어져요. 복습은 줄지만 더 자주 까먹게 돼요.", ratio)
    }

    // MARK: 필기

    private var writingTab: some View {
        Form {
            Section {
                Toggle("태블릿 펜으로 그으면 바로 필기", isOn: $pen.stylusAutoPen)
            } footer: {
                Text("선택 도구일 때도 태블릿 펜으로 바로 쓸 수 있어요. 펜 뒤쪽으로 문지르면 지워져요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 파일

    private var filesTab: some View {
        Form {
            Section {
                ForEach(ImportKind.allCases, id: \.self) { kind in
                    LabeledContent {
                        Text(kind.convertible ? extensionSummary(kind) : "그 앱에서 PDF로 내보내서 열어요")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label(kind.label, systemImage: kind.symbol)
                    }
                }
            } header: {
                Text("열 수 있는 파일")
            } footer: {
                Text("PDF가 아닌 파일은 공부용 PDF로 바꿔서 열어요. 원본은 그대로 두고, 필기는 바꾼 PDF에 저장돼요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("사진에서 글자 인식하기", isOn: $study.recognizeText)
            } footer: {
                Text("사진 속 글자를 읽어 두면 형광펜과 검색을 쓸 수 있어요. 사진이 많으면 가져오는 데 조금 걸려요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                if External.libreOffice != nil {
                    Label("설치되어 있어요", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("PPT, 엑셀, 한글(HWP) 파일을 열려면 LibreOffice가 필요해요. 무료예요. 설치하면 Word 파일도 원본 모양에 더 가깝게 열려요.")
                        .font(.callout)
                    Link("LibreOffice 받기", destination: ImportError.libreOfficeDownload)
                }
            } header: {
                Text("LibreOffice")
            }
        }
        .formStyle(.grouped)
    }

    private func extensionSummary(_ kind: ImportKind) -> String {
        let shown = kind.extensions.prefix(6).joined(separator: ", ")
        return kind.extensions.count > 6 ? "\(shown) 등" : shown
    }

    // MARK: 데이터

    private var dataTab: some View {
        Form {
            CloudSyncSection(sync: CloudSync.shared)
            Section {
                LabeledContent("필기") {
                    Text("PDF 파일 안에 저장").foregroundStyle(.secondary)
                }
                LabeledContent("가져온 문서") {
                    Text("PDF로 바꾼 파일은 Engram 폴더 안 Documents에").foregroundStyle(.secondary)
                }
                LabeledContent("카드와 기록") {
                    Text("~/Library/Application Support/Engram").foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("데이터 폴더 열기") {
                        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                            .appendingPathComponent("Engram", isDirectory: true)
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            BackupSection()
            UsageReportSection()
            UpdateSection(updates: UpdateCenter.shared)
            Section {
                HStack {
                    Text("튜토리얼")
                    Spacer()
                    Button("다시 하기") { AppState.shared.startTutorial() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 설정 > 데이터: 새 버전 알림
struct UpdateSection: View {
    @ObservedObject var updates: UpdateCenter

    var body: some View {
        Section {
            Toggle("새 버전이 나오면 알려 주기", isOn: $updates.autoCheck)
                .disabled(!updates.isConfigured)
            HStack {
                Text("지금 버전 \(updates.currentVersion ?? "-")")
                if let last = updates.lastCheck {
                    Text("· 마지막 확인 \(last.formatted(.relative(presentation: .named)))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if updates.checking { ProgressView().controlSize(.small) }
                Button("지금 확인") { updates.checkNow() }
                    .disabled(updates.checking || !updates.isConfigured)
            }
        } header: {
            Text("새 버전")
        } footer: {
            Text("하루에 한 번 GitHub에서 가장 새 버전 번호를 확인해요. 보내는 것은 앱 버전뿐이에요. 새 버전이 있으면 알려 주고, 받는 것은 직접 해요.")
        }
    }
}

/// 설정 > 데이터: iCloud 로 맥과 iPad 맞추기
struct CloudSyncSection: View {
    @ObservedObject var sync: CloudSync

    var body: some View {
        Section {
            Toggle("iCloud로 맥과 iPad 맞추기", isOn: $sync.enabled)
                .disabled(sync.state == .notConfigured)
            LabeledContent("상태") {
                Text(status).foregroundStyle(.secondary)
            }
            if !sync.otherDevices.isEmpty {
                LabeledContent("함께 쓰는 기기") {
                    Text(sync.otherDevices.joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
            if sync.root != nil {
                HStack {
                    Spacer()
                    Button("지금 맞추기") { sync.syncNow() }
                        .disabled(sync.state == .syncing)
                }
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("문서 목록, 필기한 PDF, 카드, 복습 기록을 같은 Apple 계정의 맥과 iPad에서 함께 써요. 원래 PDF 파일은 그 자리에 두고 iCloud에 사본을 둬요. 두 기기에서 같은 PDF를 고치면 나중에 고친 쪽을 쓰고, 다른 쪽은 데이터 폴더의 Backups에 남겨요.")
        }
    }

    private var status: String {
        switch sync.state {
        case .notConfigured: return "이 빌드에는 iCloud가 설정되어 있지 않아요"
        case .unavailable: return "iCloud에 로그인되어 있지 않거나 쓸 수 없어요"
        case .off: return "꺼져 있어요"
        case .syncing: return "맞추는 중…"
        case .synced(let date): return "\(date.formatted(date: .omitted, time: .shortened))에 맞췄어요"
        case .failed(let message): return message
        }
    }
}

/// 설정 > 복습: 내 기록으로 FSRS 맞추기
struct FSRSTuningSection: View {
    @ObservedObject var study: StudySettings
    @ObservedObject var tuning: FSRSTuning
    @State private var message: String?

    var body: some View {
        Section {
            Toggle("한 달에 한 번 저절로 맞추기", isOn: $study.fsrsAutoFit)
            VStack(alignment: .leading, spacing: 4) {
                Text(status)
                if let fit = study.fsrsFit {
                    Text(lossLine(fit))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                if tuning.running { ProgressView().controlSize(.small) }
                Button("기본값으로") {
                    tuning.reset(settings: study)
                    message = "기본값으로 돌아갔어요. 다음 복습부터 적용돼요."
                }
                .disabled(study.fsrsParameters == nil || tuning.running)
                Button("지금 맞추기") { fitNow() }
                    .disabled(tuning.running)
            }
        } header: {
            Text("내 기록으로 맞추기")
        } footer: {
            Text("복습 기록으로 FSRS-6 매개변수 21개를 다시 맞춰요. 새 값이 지금 값보다 내 기록을 더 잘 맞힐 때만 바꾸고, 이미 잡힌 복습 날짜는 그대로 둔 채 다음 복습부터 써요. 계산은 이 기기에서만 해요.")
        }
    }

    private var status: String {
        guard study.fsrsParameters != nil, let fit = study.fsrsFit else { return "기본 매개변수를 쓰고 있어요." }
        return "복습 \(fit.reviews.formatted())번으로 맞춘 값을 쓰고 있어요 · \(fit.date.formatted(date: .abbreviated, time: .omitted))"
    }

    private func lossLine(_ fit: FSRSFitRecord) -> String {
        let before = String(format: "%.3f", fit.lossBefore)
        let after = String(format: "%.3f", fit.lossAfter)
        if fit.applied {
            let cut = fit.lossBefore > 0 ? Int(((1 - fit.lossAfter / fit.lossBefore) * 100).rounded()) : 0
            return "예측 오차 \(before) → \(after) (\(cut)% 줄었어요, 낮을수록 잘 맞혀요)"
        }
        return "마지막으로 맞춘 값(오차 \(after))이 지금 값(\(before))보다 낫지 않아서 그대로 뒀어요."
    }

    private func fitNow() {
        message = nil
        Task { @MainActor in
            switch await tuning.refit(settings: study, force: true) {
            case .needMore(let n):
                message = "하루 넘게 지나서 본 복습이 \(FSRSOptimizer.minimumReviews)번은 있어야 맞출 수 있어요 (지금 \(n)번)."
            case .fitted(let fit):
                message = fit.applied ? "새 값을 쓰기 시작했어요." : nil
            case .notDue:
                break
            }
        }
    }
}
