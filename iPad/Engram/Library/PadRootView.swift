import EngramCore
import EngramLibrary
import EngramViews
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// 왼쪽: 공부(복습·틀린 문제·공부 기록)와 폴더별 문서. 오른쪽: 고른 화면.
/// iPhone 에서는 PhoneRootView 가 대신 쓰인다.
struct PadRootView: View {
    /// 카드 후보 창 등에서 설정을 열어 달라고 할 때
    static let openSettings = Notification.Name("EngramPadOpenSettings")

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: CloudSync
    @EnvironmentObject private var settings: StudySettings
    @EnvironmentObject private var route: AppRoute
    @EnvironmentObject private var focus: FocusFilter

    enum Destination: Hashable {
        case review
        case mistakes
        case calendar
        case document(UUID)
    }

    @State private var selection: Destination? = .review
    @State private var importing = false
    @State private var importTarget: UUID?
    @State private var showSettings = false
    @State private var importError: String?
    @State private var folderDraft: PadFolderDraft?
    @State private var surveying = false
    @State private var cram: PadCram?
    /// 위젯·바로가기에서 연 'N분 복습'
    @State private var quick: QuickReview?

    private var folders: [Folder] { store.folders }

    private func documents(in folder: UUID?) -> [DocumentRecord] {
        let rank = ReviewQueue.documentRank(store)
        return store.documents(inFolder: folder).filter { !$0.practice }
            .sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }

    private var mistakeCount: Int {
        ProblemReview.repeatedMisses(cards: store.realCards, log: store.reviewLog).count
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("공부") {
                    NavigationLink(value: Destination.review) {
                        row("복습", symbol: "rectangle.stack", count: store.dueCards(scope: focus.scope(in: store)).count)
                    }
                    NavigationLink(value: Destination.mistakes) {
                        row("틀린 문제", symbol: "exclamationmark.arrow.triangle.2.circlepath", count: mistakeCount)
                    }
                    NavigationLink(value: Destination.calendar) {
                        row("공부 기록", symbol: "calendar", count: 0)
                    }
                }
                ForEach(folders) { folder in
                    Section {
                        docRows(documents(in: folder.id))
                    } header: {
                        folderHeader(folder)
                    }
                }
                Section(folders.isEmpty ? "문서" : "폴더 밖 문서") {
                    let loose = documents(in: nil)
                    if loose.isEmpty && store.documents.filter({ !$0.practice }).isEmpty {
                        Text("오른쪽 위 + 로 PDF를 가져오세요. iCloud를 켜 두면 맥에서 연 문서도 여기 보여요.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    docRows(loose)
                }
            }
            .navigationTitle("Engram")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            importTarget = nil
                            importing = true
                        } label: {
                            Label("PDF 가져오기", systemImage: "doc.badge.plus")
                        }
                        Button {
                            folderDraft = PadFolderDraft()
                        } label: {
                            Label("새 폴더", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Label("더하기", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        PadSyncBadge(state: sync.state)
                        Spacer()
                        Button {
                            showSettings = true
                        } label: {
                            Label("설정", systemImage: "gearshape")
                        }
                    }
                }
            }
        } detail: {
            NavigationStack {
                switch selection {
                case .document(let id):
                    if let doc = store.document(id) {
                        PadReaderScreen(doc: doc).id(id)
                    } else {
                        ContentUnavailableView("문서를 찾을 수 없어요", systemImage: "doc")
                    }
                case .mistakes:
                    PadReviewView(mode: .mistakes).id("mistakes")
                case .calendar:
                    PadCalendarScreen { ids, title in cram = PadCram(cardIDs: ids, title: title) }
                case .review, nil:
                    PadReviewView().id("review")
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                var last: UUID?
                for url in urls {
                    do {
                        let doc = try PadImporter.importPDF(url, store: store, sync: sync)
                        if let importTarget { store.moveDocument(doc.id, to: importTarget) }
                        last = doc.id
                    } catch {
                        importError = error.localizedDescription
                    }
                }
                if let last { selection = .document(last) }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showSettings) {
            PadSettingsView()
        }
        .sheet(item: $folderDraft) { draft in
            PadFolderSheet(draft: draft)
        }
        .sheet(item: $cram) { c in
            NavigationStack {
                PadReviewView(mode: .cards(c.cardIDs, c.title))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("닫기") { cram = nil } }
                    }
            }
        }
        .sheet(isPresented: $surveying) {
            ProfileSurveySheet(initial: nil) { surveying = false }
        }
        .sheet(item: $quick) { q in
            NavigationStack {
                PadReviewView(limit: q.cards)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("닫기") { quick = nil } }
                    }
            }
        }
        .onReceive(route.$pending) { handle($0) }
        .onReceive(NotificationCenter.default.publisher(for: PadBackupSection.libraryReplaced)) { _ in
            // 되살린 뒤에는 열려 있던 문서를 닫는다 (예전 PDF 를 계속 고치지 않게)
            if case .document = selection { selection = .review }
        }
        .alert("가져오지 못했어요", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .onAppear {
            // 처음 켤 때 나를 알려 주는 설문 (건너뛸 수 있다)
            if !settings.profileAsked { surveying = true }
            handle(route.pending)
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.openSettings)) { _ in
            showSettings = true
        }
    }

    /// 위젯·바로가기·Siri 요청
    private func handle(_ link: EngramLink?) {
        guard let link else { return }
        route.pending = nil
        switch link {
        case .review(let minutes):
            if let minutes {
                let today = store.todaySnapshot(scope: focus.scope(in: store))
                quick = QuickReview(minutes: minutes, cards: max(1, today.cards(forMinutes: minutes)))
            } else {
                selection = .review
            }
        case .mistakes:
            selection = .mistakes
        case .today:
            selection = .review
        }
    }

    private func row(_ title: String, symbol: String, count: Int) -> some View {
        Label {
            HStack {
                Text(title)
                Spacer()
                if count > 0 {
                    Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    @ViewBuilder
    private func docRows(_ docs: [DocumentRecord]) -> some View {
        ForEach(docs) { doc in
            NavigationLink(value: Destination.document(doc.id)) {
                PadDocRow(doc: doc, cards: store.cards(docID: doc.id).count)
            }
            .contextMenu {
                if !folders.isEmpty {
                    Menu("폴더로 옮기기") {
                        ForEach(folders) { f in
                            Button(f.name) { store.moveDocument(doc.id, to: f.id) }
                        }
                    }
                }
                if doc.folderID != nil {
                    Button("폴더에서 빼기") { store.moveDocument(doc.id, to: nil) }
                }
                Button("지우기", role: .destructive) { delete(doc) }
            }
        }
        .onDelete { offsets in
            for doc in offsets.map({ docs[$0] }) { delete(doc) }
        }
    }

    private func folderHeader(_ folder: Folder) -> some View {
        HStack {
            Text(folder.name)
            if let dday = folder.ddayLabel {
                Text(dday)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            }
            Spacer()
            Menu {
                Button("고치기") { folderDraft = PadFolderDraft(folder) }
                Button("이 폴더로 PDF 가져오기") {
                    importTarget = folder.id
                    importing = true
                }
                Button("폴더 지우기 (문서는 남아요)", role: .destructive) { store.removeFolder(folder.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("\(folder.name) 폴더 메뉴")
        }
    }

    private func delete(_ doc: DocumentRecord) {
        // 앱 안에 복사해 둔 PDF 도 치운다 (iCloud 사본은 동기화가 치운다)
        if !doc.path.isEmpty, doc.path.hasPrefix(Store.managedDirectory.path) {
            try? FileManager.default.removeItem(atPath: doc.path)
        }
        if case .document(doc.id) = selection { selection = .review }
        store.removeDocument(doc.id)
    }
}

/// 달력에서 고른 날의 카드를 몰아서 다시 풀기
struct PadCram: Identifiable {
    let id = UUID()
    let cardIDs: [UUID]
    let title: String
}

/// 공부 기록 달력 (맥과 같은 화면)
struct PadCalendarScreen: View {
    let onCram: ([UUID], String) -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                StudyCalendar(weeks: min(53, max(12, Int((geo.size.width - 60) / 16))), onCram: onCram)
                    .padding(24)
            }
        }
        .navigationTitle("공부 기록")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 폴더

struct PadFolderDraft: Identifiable {
    let id = UUID()
    var folderID: UUID?
    var name = ""
    var hasExam = false
    var exam = Date().addingTimeInterval(14 * 86_400)
    var subject: StudySubject?

    init() {}

    init(_ folder: Folder) {
        folderID = folder.id
        name = folder.name
        hasExam = folder.examDate != nil
        exam = folder.examDate ?? exam
        subject = folder.subject.flatMap(StudySubject.init(rawValue:))
    }
}

/// 폴더 만들기·고치기: 이름, 시험 날짜(학교 학사일정에서 찾기), 과목
struct PadFolderSheet: View {
    @State var draft: PadFolderDraft
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var findingExam = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("이름 (예: 생명과학 I)", text: $draft.name)
                Section {
                    Toggle("시험 날짜", isOn: $draft.hasExam)
                    if draft.hasExam {
                        DatePicker("날짜", selection: $draft.exam, displayedComponents: .date)
                        Button("우리 학교 학사일정에서 찾기") { findingExam = true }
                    }
                } footer: {
                    Text("시험 날짜를 넣으면 이 폴더 카드는 시험 1~3일 전에 한 번은 나오도록 일정을 당겨요.")
                }
                Section {
                    Picker("과목", selection: $draft.subject) {
                        Text("정하지 않음").tag(StudySubject?.none)
                        ForEach(StudySubject.allCases) { s in
                            Text(s.label).tag(StudySubject?.some(s))
                        }
                    }
                } footer: {
                    Text("과목을 정하면 이 폴더 문서는 그 과목에 맞는 복습 단계를 써요.")
                }
            }
            .navigationTitle(draft.folderID == nil ? "새 폴더" : "폴더 고치기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save() }
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $findingExam) {
                SchoolExamSheet(mode: .pick { date in
                    draft.exam = date
                    draft.hasExam = true
                })
            }
        }
    }

    private func save() {
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        let exam = draft.hasExam ? draft.exam : nil
        let id: UUID
        if let existing = draft.folderID {
            id = existing
            store.updateFolder(existing) {
                $0.name = name
                $0.examDate = exam
            }
        } else {
            id = store.addFolder(name: name, colorIndex: store.folders.count, examDate: exam).id
        }
        store.setSubject(draft.subject, forFolder: id)
        dismiss()
    }
}

struct PadDocRow: View {
    let doc: DocumentRecord
    let cards: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(doc.title).lineLimit(2)
            HStack(spacing: 8) {
                Text("\(doc.pageCount)쪽")
                if cards > 0 { Text("카드 \(cards)장") }
                if doc.lastPage > 0 { Text("\(Int(doc.progress * 100))% 읽음") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct PadSyncBadge: View {
    let state: CloudSync.State

    var body: some View {
        Label(text, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var text: String {
        switch state {
        case .notConfigured: return "iCloud 설정 전"
        case .unavailable: return "iCloud 꺼짐"
        case .off: return "동기화 꺼짐"
        case .syncing: return "맞추는 중…"
        case .synced: return "iCloud와 맞춤"
        case .failed: return "동기화 문제"
        }
    }

    private var symbol: String {
        switch state {
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .synced: return "checkmark.icloud"
        case .failed: return "exclamationmark.icloud"
        default: return "icloud.slash"
        }
    }
}

/// PDF 를 라이브러리로 가져온다. iCloud 를 쓰면 iCloud 의 Engram 폴더에, 아니면 앱 안에 복사한다.
enum PadImporter {
    enum Failure: LocalizedError {
        case unreadable(String)
        case copy(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "‘\(name)’ 을 PDF로 읽을 수 없어요. 잠긴 PDF인지 확인해 주세요."
            case .copy(let name): return "‘\(name)’ 을 복사하지 못했어요."
            }
        }
    }

    static func importPDF(_ url: URL, store: Store, sync: CloudSync) throws -> DocumentRecord {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else { throw Failure.unreadable(name) }
        let id = UUID()
        let title = url.deletingPathExtension().lastPathComponent
        if let dest = sync.newLibraryPDFURL(for: id) {
            guard CloudSync.coordinatedCopy(from: url, to: dest, date: nil) else { throw Failure.copy(name) }
            let record = store.addDocument(id: id, title: title, path: "", pageCount: pdf.pageCount)
            sync.syncSoon()
            return record
        }
        let dest = Store.managedDirectory.appendingPathComponent(id.uuidString + ".pdf")
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            throw Failure.copy(name)
        }
        return store.addDocument(id: id, title: title, path: dest.path, pageCount: pdf.pageCount)
    }
}

struct PadSettingsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: CloudSync
    @EnvironmentObject private var settings: StudySettings
    @EnvironmentObject private var focus: FocusFilter
    @Environment(\.dismiss) private var dismiss
    /// iPhone 의 설정 탭 (닫기 단추가 없다)
    var inTab = false
    @State private var surveying = false
    @State private var findingExams = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let profile = settings.profile {
                        LabeledContent("지금 나", value: profile.summary)
                    }
                    Button(settings.profile == nil ? "나를 알려 주기 (설문)" : "설문 다시 하기") { surveying = true }
                    Button("학교 시험 기간을 폴더에 넣기") { findingExams = true }
                } header: {
                    Text("나")
                } footer: {
                    Text("학년·목표에 맞춰 폴더, 하루 새 카드 수, 평가 버튼을 추천해요. 고른 것만 바꿔요.")
                }
                Section {
                    Toggle("iCloud로 맥과 맞추기", isOn: $sync.enabled)
                        .disabled(sync.state == .notConfigured)
                    LabeledContent("상태") { PadSyncBadge(state: sync.state) }
                    if !sync.otherDevices.isEmpty {
                        LabeledContent("함께 쓰는 기기", value: sync.otherDevices.joined(separator: ", "))
                    }
                    if sync.root != nil {
                        Button("지금 맞추기") { sync.syncNow() }
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("문서 목록, 필기한 PDF, 카드, 복습 기록을 같은 Apple 계정의 맥과 함께 써요. 두 기기에서 따로 한 복습은 기록대로 합쳐요.")
                }
                Section("복습") {
                    VStack(alignment: .leading) {
                        Text("목표 기억률 \(Int((settings.retention * 100).rounded()))%")
                        Slider(value: $settings.retention, in: 0.8...0.95, step: 0.01)
                    }
                    Stepper("하루 새 카드 \(settings.newPerDay == 0 ? "제한 없음" : "\(settings.newPerDay)장")",
                            value: $settings.newPerDay, in: 0...200, step: 5)
                    Toggle("두 버튼으로 평가 (다시 / 알았어요)", isOn: $settings.twoButtons)
                    Toggle("가리기에서 떠올렸는지 묻기", isOn: $settings.recallFeedback)
                }
                PadBackupSection()
                PadAnkiSection()
                PadUsageReportSection()
                Section {
                    if let label = focus.label(in: store) {
                        LabeledContent("지금 복습하는 폴더", value: label)
                        Button("필터 끄기") { focus.folderIDs = [] }
                    }
                } header: {
                    Text("집중 모드")
                } footer: {
                    Text("설정 앱 › 집중 모드 › (집중 모드 고르기) › 집중 모드 필터 › Engram 에서 폴더를 고르면, 그 집중 모드가 켜져 있는 동안 그 폴더의 카드만 복습하고 위젯도 그 폴더만 세요.")
                }
                Section {
                    NavigationLink("AI 도우미") {
                        AssistantSettingsTab(study: settings)
                            .navigationTitle("AI 도우미")
                    }
                } footer: {
                    Text("카드 후보 찾기와 서술형 답 짚어 주기에 써요. 기본은 기기 안 AI(또는 규칙)이고, 원하면 내 Claude API 키를 넣어요.")
                }
            }
            .navigationTitle("설정")
            .toolbar {
                if !inTab {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("완료") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $surveying) {
                ProfileSurveySheet(initial: settings.profile) { surveying = false }
            }
            .sheet(isPresented: $findingExams) {
                SchoolExamSheet(mode: .assign)
            }
        }
    }
}
