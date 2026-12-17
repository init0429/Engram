import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var updates = UpdateCenter.shared
    @State private var showWelcome = false
    @State private var showSurvey = false

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 340)
        } detail: {
            detail
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { Importer.isSupported($0) || $0.pathExtension.lowercased() == "apkg" }
            guard !files.isEmpty else { return false }
            app.open(urls: files)
            return true
        }
        .overlay(alignment: .bottomTrailing) {
            // 새 버전 알림: 복습하거나 문서를 읽는 중에는 가리지 않는다 (홈·폴더·카드로 돌아오면 보인다)
            if let release = updates.available, showsUpdateBanner {
                UpdateBanner(release: release, updates: updates)
                    .padding(18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: updates.available)
        .overlay {
            if let status = app.importStatus {
                ImportingOverlay(message: status, onCancel: app.importCancel)
            }
        }
        .onAppear {
            // 처음이면 나를 먼저 묻고, 그다음 환영 화면. 예전부터 쓰던 사람에게도 설문은 한 번 묻는다.
            if !StudySettings.shared.profileAsked {
                showSurvey = true
            } else if !Tutorial.shared.hasOnboarded {
                showWelcome = true
            }
        }
        .sheet(isPresented: $showSurvey) {
            ProfileSurveySheet {
                showSurvey = false
                if !Tutorial.shared.hasOnboarded {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showWelcome = true }
                }
            }
        }
        .sheet(isPresented: $showWelcome) {
            WelcomeSheet(
                onStart: {
                    Tutorial.shared.hasOnboarded = true
                    showWelcome = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { app.startTutorial() }
                },
                onSkip: {
                    Tutorial.shared.hasOnboarded = true
                    showWelcome = false
                }
            )
        }
        .sheet(isPresented: $app.showPalette) {
            CommandPalette()
                .environmentObject(app)
                .environmentObject(store)
        }
        .sheet(item: $app.folderDraft) { draft in
            FolderEditorSheet(draft: draft)
                .environmentObject(app)
        }
        .sheet(item: $app.predictionAsk) { ask in
            PredictionSheet(ask: ask)
                .environmentObject(store)
        }
        .onChange(of: app.selection) { old, new in
            if new == .review, old != .review { app.saveAll() }
            if old == .review, new != .review { app.review = nil }
        }
    }

    private var showsUpdateBanner: Bool {
        switch app.selection {
        case .review, .document: return false
        default: return true
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch app.selection {
        case .review:
            ReviewView(request: app.review)
                .id(app.review?.id)
        case .cards:
            CardLibraryView()
        case .search:
            GlobalSearchView(search: app.librarySearch)
        case .folder(let id):
            FolderView(folderID: id)
        case .document(let id):
            if let doc = store.document(id) {
                if let c = app.controller(for: doc) {
                    ReaderView(controller: c)
                        .id(id)
                } else {
                    MissingFileView(doc: doc)
                }
            } else {
                HomeView()
            }
        default:
            HomeView()
        }
    }
}

// MARK: - 사이드바

struct Sidebar: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var study = StudySettings.shared
    /// 접어 둔 폴더 (쉼표로 이은 UUID)
    @AppStorage("collapsedFolders") private var collapsedRaw = ""

    var body: some View {
        List(selection: $app.selection) {
            Section {
                Label("홈", systemImage: "house")
                    .tag(SidebarItem.home)
                Label("복습", systemImage: "rectangle.stack")
                    .badge(store.dueCount())
                    .tag(SidebarItem.review)
                Label("카드 보관함", systemImage: "square.stack.3d.up")
                    .tag(SidebarItem.cards)
                Label("전체 검색", systemImage: "magnifyingglass")
                    .tag(SidebarItem.search)
            }

            if !store.folders.isEmpty {
                Section("폴더") {
                    ForEach(store.folders) { folder in
                        folderRow(folder)
                        if !isCollapsed(folder.id) {
                            ForEach(store.documents(inFolder: folder.id)) { doc in
                                docRow(doc)
                                    .padding(.leading, 16)
                            }
                        }
                    }
                }
            }

            Section {
                ForEach(store.documents(inFolder: nil)) { doc in
                    docRow(doc)
                }
            } header: {
                Text(store.folders.isEmpty ? "문서" : "폴더 밖 문서")
                    .dropDestination(for: String.self) { items, _ in
                        app.moveDocuments(items, to: nil)
                    }
            }
        }
        .listStyle(.sidebar)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    app.newFolder()
                } label: {
                    Label("새 폴더", systemImage: "folder.badge.plus")
                }
                .help("새 폴더 (⇧⌘N)")
                Button {
                    app.presentOpenPanel()
                } label: {
                    Label("파일 열기", systemImage: "plus")
                }
                .help("파일 열기 (⌘O)")
            }
        }
    }

    // MARK: 폴더 줄

    private func folderRow(_ folder: Folder) -> some View {
        let due = store.dueCount(docIDs: store.docIDs(inFolder: folder.id))
        return HStack(spacing: 6) {
            Button {
                toggleCollapsed(folder.id)
            } label: {
                Image(systemName: isCollapsed(folder.id) ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCollapsed(folder.id) ? "\(folder.name) 펼치기" : "\(folder.name) 접기")
            Image(systemName: "folder.fill")
                .foregroundStyle(folder.color)
            Text(folder.name).lineLimit(1)
            Spacer(minLength: 4)
            if let dday = folder.ddayLabel, (folder.daysLeft ?? -1) >= 0 {
                Text(dday)
                    .font(.caption2.bold())
                    .foregroundStyle(folder.color)
            }
            if due > 0 {
                Text("\(due)")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .tag(SidebarItem.folder(folder.id))
        .dropDestination(for: String.self) { items, _ in
            app.moveDocuments(items, to: folder.id)
        }
        .contextMenu {
            Button("이 폴더 복습") { app.startReview(folder: folder) }
            Button("전부 몰아보기") { app.startCram(folder: folder) }
            Divider()
            Button("폴더 고치기…") { app.editFolder(folder) }
            Divider()
            Button("폴더 지우기…", role: .destructive) { app.deleteFolder(folder) }
        }
    }

    // MARK: 문서 줄

    private func docRow(_ doc: DocumentRecord) -> some View {
        DocRow(doc: doc, due: store.dueCount(docID: doc.id))
            .tag(SidebarItem.document(doc.id))
            .draggable(doc.id.uuidString)
            .contextMenu {
                Button("이 문서 복습") { app.startReview(docID: doc.id) }
                Menu("폴더로 옮기기") {
                    ForEach(store.folders) { folder in
                        Button(folder.name) { store.moveDocument(doc.id, to: folder.id) }
                            .disabled(doc.folderID == folder.id)
                    }
                    if !store.folders.isEmpty { Divider() }
                    Button("새 폴더…") { app.newFolder(moving: doc.id) }
                    if doc.folderID != nil {
                        Button("폴더에서 빼기") { store.moveDocument(doc.id, to: nil) }
                    }
                }
                if study.subjectStages {
                    SubjectPicker(subject: subjectBinding(doc.id))
                }
                Divider()
                Button("학습 노트 내보내기…") { app.exportNotes(docID: doc.id) }
                Button("카드 내보내기 (Anki 덱)…") { app.exportAnkiPackage(docID: doc.id) }
                Button("카드 내보내기 (Anki CSV)…") { app.exportCards(docID: doc.id) }
                Button("필기 포함 PDF로 저장…") { app.exportAnnotatedPDF(doc) }
                Divider()
                if doc.isImported {
                    Button("원본 파일 보기") { app.revealSource(doc) }
                    Button("원본에서 다시 가져오기…") { app.reimport(doc) }
                } else {
                    Button("Finder에서 보기") {
                        if let url = store.resolvedURL(for: doc) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                }
                Divider()
                Button("라이브러리에서 제거", role: .destructive) { app.remove(doc) }
            }
    }

    private func subjectBinding(_ id: UUID) -> Binding<StudySubject?> {
        Binding(
            get: { store.subject(ofDoc: id) },
            set: { store.setSubject($0, forDoc: id) }
        )
    }

    // MARK: 접기

    private var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: ",").map(String.init))
    }

    private func isCollapsed(_ id: UUID) -> Bool {
        collapsed.contains(id.uuidString)
    }

    private func toggleCollapsed(_ id: UUID) {
        var set = collapsed
        if set.contains(id.uuidString) {
            set.remove(id.uuidString)
        } else {
            set.insert(id.uuidString)
        }
        collapsedRaw = set.sorted().joined(separator: ",")
    }
}

struct DocRow: View {
    let doc: DocumentRecord
    let due: Int
    @ObservedObject private var study = StudySettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: doc.importKind.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                    .help(doc.importKind.label)
                Text(doc.title).lineLimit(1)
                if let s = doc.activeSubject {
                    Image(systemName: s.symbol)
                        .font(.caption2)
                        .foregroundStyle(s.color)
                        .help("\(s.label) 복습 단계로 풀어요")
                }
                if doc.practice {
                    Text("연습")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange.opacity(0.18)))
                        .foregroundStyle(.orange)
                        .help("튜토리얼 연습 문서예요. 여기서 만든 카드는 실제 복습과 기록에 들어가지 않아요.")
                }
                Spacer(minLength: 4)
                if due > 0 {
                    Text("\(due)")
                        .font(.caption2.bold().monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .foregroundStyle(Color.accentColor)
                }
            }
            HStack(spacing: 6) {
                ProgressView(value: doc.progress)
                    .progressViewStyle(.linear)
                    .controlSize(.mini)
                    .frame(width: 70)
                Text("p.\(doc.lastPage + 1)/\(doc.pageCount)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 과목 고르기 (메뉴 안에서는 체크 표시가 붙은 하위 메뉴로 보인다)
struct SubjectPicker: View {
    @Binding var subject: StudySubject?

    var body: some View {
        Picker(selection: $subject) {
            Text("정하지 않음 (기본 복습)").tag(StudySubject?.none)
            Divider()
            ForEach(StudySubject.allCases) { s in
                Label(s.label, systemImage: s.symbol).tag(StudySubject?.some(s))
            }
        } label: {
            Label("과목", systemImage: "graduationcap")
        }
    }
}

struct MissingFileView: View {
    let doc: DocumentRecord
    @EnvironmentObject var app: AppState

    var body: some View {
        ContentUnavailableView {
            Label("\(doc.title) 파일을 열 수 없어요", systemImage: "doc.questionmark")
        } description: {
            Text("파일을 옮겼거나 지웠을 수 있어요. 카드랑 기록은 그대로 있어요.")
        } actions: {
            if doc.isImported {
                Button("원본에서 다시 만들기") { app.reimport(doc, confirm: false) }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("파일 다시 찾기…") { app.relocate(doc) }
                    .buttonStyle(.borderedProminent)
            }
            Button("라이브러리에서 제거", role: .destructive) { app.remove(doc) }
        }
    }
}

/// 파일을 가져오는 동안 창 위에 띄우는 안내
struct ImportingOverlay: View {
    let message: String
    var onCancel: (() -> Void)? = nil
    @State private var cancelling = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text(message)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("파일이 크면 조금 걸려요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let onCancel {
                    Button(cancelling ? "멈추는 중…" : "그만하기") {
                        cancelling = true
                        onCancel()
                    }
                    .disabled(cancelling)
                    .help("지금 읽는 쪽까지만 하고 멈춰요. 읽은 쪽은 그대로 쓸 수 있어요.")
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 26)
            .frame(minWidth: 280)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .windowBackgroundColor)))
            .shadow(color: .black.opacity(0.25), radius: 20, y: 6)
        }
        .transition(.opacity)
    }
}
