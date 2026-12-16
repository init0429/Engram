import AppKit
import PDFKit
import SwiftUI

struct PDFRepresentable: NSViewRepresentable {
    let controller: ReaderController

    func makeNSView(context: Context) -> StudyPDFView { controller.pdfView }
    func updateNSView(_ nsView: StudyPDFView, context: Context) {}
}

struct ThumbnailRepresentable: NSViewRepresentable {
    let pdfView: PDFView

    func makeNSView(context: Context) -> PDFThumbnailView {
        let t = PDFThumbnailView()
        t.pdfView = pdfView
        t.thumbnailSize = NSSize(width: 86, height: 112)
        t.backgroundColor = NSColor.windowBackgroundColor
        t.allowsDragging = false
        return t
    }

    func updateNSView(_ nsView: PDFThumbnailView, context: Context) {}
}

struct ReaderView: View {
    @ObservedObject var controller: ReaderController
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var study = StudySettings.shared
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("showThumbnails") private var showThumbs = true
    @AppStorage("leftPanel") private var leftPanel = "pages"

    var body: some View {
        HStack(spacing: 0) {
            if showThumbs {
                leftColumn
                Divider()
            }
            VStack(spacing: 0) {
                banners
                pdfArea
            }
        }
        .navigationTitle(controller.title)
        .navigationSubtitle("p. \(controller.currentPage + 1) / \(controller.pageCount)")
        .inspector(isPresented: $showInspector) {
            InspectorView(controller: controller, clock: controller.clock)
                .environmentObject(app)
                .environmentObject(Store.shared)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 440)
        }
        .toolbar { toolbar }
        .searchable(text: $controller.searchText, placement: .toolbar, prompt: "문서에서 찾기")
        .onSubmit(of: .search) { controller.runSearch() }
        .onChange(of: controller.searchText) { _, new in
            if new.isEmpty { controller.clearSearch() }
        }
        .sheet(item: $controller.pendingQuestion) { pending in
            QuestionSheet(
                question: pending.question,
                answer: pending.answer,
                rubric: pending.rubric,
                steps: pending.steps,
                isEditing: pending.editingID != nil,
                onDelete: pending.editingID.map { id -> (() -> Void) in { controller.deleteQuestion(id: id) } }
            ) { q, a, shape in
                controller.addQuestion(q, answer: a, at: pending, shape: shape)
            }
        }
        .sheet(item: $controller.pendingProblem) { pending in
            ProblemSheet(docID: controller.docID, pending: pending) { draft, pickSolution in
                controller.createProblem(pending, draft: draft, pickSolution: pickSolution)
            }
        }
        .sheet(isPresented: $controller.sessionEnded) {
            SessionEndSheet(controller: controller)
                .environmentObject(app)
        }
        .sheet(isPresented: $controller.breakOver) {
            BreakOverSheet(controller: controller)
        }
        .sheet(isPresented: $controller.showingSuggestions) {
            CardSuggestionsSheet(controller: controller)
        }
        .sheet(item: $controller.recallCheck) { check in
            RecallCheckSheet(check: check) { remembered, practiceMissed in
                finishRecallCheck(check, remembered: remembered, practiceMissed: practiceMissed)
            }
        }
        .onAppear { controller.activate() }
        .onDisappear { controller.deactivate() }
    }

    /// 문서 위쪽 안내: 원본 바뀜 / 먼저 떠올려 보기 / 글자 인식 / 카드 후보
    @ViewBuilder
    private var banners: some View {
        if controller.sourceChanged {
            SourceChangedBanner(
                exportsAsPDF: Store.shared.document(controller.docID)?.importKind == .iwork,
                onReimport: {
                    if let record = Store.shared.document(controller.docID) { app.reimport(record) }
                },
                onDismiss: { controller.sourceChanged = false }
            )
            Divider()
        }
        if let offer = controller.pretest {
            PretestBanner(offer: offer, onStart: { startPretest(offer) },
                          onDismiss: { controller.pretest = nil })
            Divider()
        }
        if controller.offersTextRecognition {
            TextRecognitionBanner(onStart: { app.recognizeText(controller) },
                                  onDismiss: { controller.dismissTextRecognition() })
            Divider()
        }
        // 먼저 떠올려 보기를 권할 때는 겹치지 않게 기다린다
        if controller.suggestionBanner, controller.pretest == nil, let found = controller.suggestions, !found.isEmpty {
            CardSuggestionBanner(count: found.count,
                                 onOpen: { controller.openSuggestions() },
                                 onDismiss: { controller.dismissSuggestionBanner() })
            Divider()
        }
    }

    private var pdfArea: some View {
        PDFRepresentable(controller: controller)
            .overlay {
                if controller.covering {
                    CoverView(onDone: { controller.endCover(check: true) },
                              onPeek: { controller.endCover(check: false) })
                }
            }
            .overlay(alignment: .bottom) { bottomBar }
    }

    /// 아래쪽: 튜토리얼 / 안내 / 떠올렸는지 묻기 / 상태
    private var bottomBar: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TutorialCoach()
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                if let note = controller.coach {
                    CoachBubble(note: note) { controller.coach = nil }
                }
                if controller.recallPrompt != nil {
                    RecallPromptBar(onForgot: { controller.rateRecall(.again) },
                                    onRemembered: { controller.rateRecall(.good) },
                                    onSkip: { controller.skipRecallPrompt() })
                } else {
                    StatusPill(controller: controller)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.15), value: controller.coach)
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func finishRecallCheck(_ check: ReaderController.RecallCheck, remembered: Set<UUID>, practiceMissed: Bool) {
        let missed = controller.finishRecallCheck(check, remembered: remembered)
        guard practiceMissed, !missed.isEmpty else { return }
        let docID = controller.docID
        // 시트가 닫힌 다음 화면을 바꾼다
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            AppState.shared.startCram(cardIDs: missed, title: "놓친 것 다시 보기", returnTo: docID)
        }
    }

    private func startPretest(_ offer: ReaderController.PretestOffer) {
        controller.pretest = nil
        switch offer {
        case .due:
            app.startReview(docID: controller.docID)
        case .warmup(let ids):
            app.startCram(cardIDs: ids, title: "\(controller.title) 몸풀기", returnTo: controller.docID)
        }
    }

    /// 왼쪽: 페이지 미리보기 / 목차 / 책갈피
    @ViewBuilder
    private var leftColumn: some View {
        let hasOutline = !controller.outline.isEmpty
        let panel = (leftPanel == "outline" && !hasOutline) ? "pages" : leftPanel
        let wide = panel != "pages"
        VStack(spacing: 0) {
            Picker("", selection: $leftPanel) {
                Image(systemName: "square.grid.2x2").help("페이지").tag("pages")
                if hasOutline {
                    Image(systemName: "list.bullet.indent").help("목차").tag("outline")
                }
                Image(systemName: "bookmark").help("책갈피").tag("bookmarks")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(6)
            Divider()
            if panel == "bookmarks" {
                bookmarkList
            } else if panel == "outline" {
                List(controller.outline, children: \.children) { node in
                    Button {
                        if let p = node.page { controller.go(to: p) }
                    } label: {
                        Text(node.title)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(node.page == nil)
                }
                .listStyle(.sidebar)
            } else {
                ThumbnailRepresentable(pdfView: controller.pdfView)
            }
        }
        .frame(width: wide ? 230 : 128)
    }

    @ViewBuilder
    private var bookmarkList: some View {
        let pages = store.document(controller.docID)?.bookmarks ?? []
        if pages.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "bookmark")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
                Text("책갈피가 없어요")
                    .font(.callout)
                Text("다시 볼 페이지에서 ⌘D를 누르세요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(pages, id: \.self) { page in
                Button {
                    controller.go(toPage: page)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("p.\(page + 1)").font(.callout.weight(.semibold))
                            Text(pagePreview(page))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("책갈피 지우기") { store.removeBookmark(docID: controller.docID, page: page) }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func pagePreview(_ index: Int) -> String {
        let text = controller.document.page(at: index)?.string ?? ""
        let line = TextContext.normalize(String(text.prefix(160)))
        return line.isEmpty ? "(글자 없음)" : String(line.prefix(60))
    }

    // 툴바에는 자주 쓰는 네 가지만 둔다: 도구, 형광펜 색, 가리기, 정리 패널.
    // 나머지(책갈피, 집중 타이머, 필기 페이지, 보기 방식, 내보내기)는 '더 보기' 메뉴와 메뉴 막대의 '문서' 메뉴에 있다.
    // 단축키(V H P E O Q, 1~4, R, ⌘D, ⌥⌘I)는 그대로다.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 10) {
                ToolMenu(controller: controller)
                if controller.tool == .pen {
                    PenPalette()
                } else {
                    MarkPicker(controller: controller)
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            // 집중 타이머는 돌아갈 때만 남은 시간을 보여 준다 (시작은 더 보기 메뉴)
            RunningTimerView(clock: controller.clock,
                             stop: { controller.stopFocus() },
                             stopBreak: { controller.stopBreak() })

            Toggle(isOn: $controller.recallMode) {
                Label("가리기", systemImage: controller.recallMode ? "eye.slash.fill" : "eye.slash")
            }
            .toggleStyle(.button)
            .help("가리기 모드 (R)")

            if controller.recallMode {
                Button {
                    controller.hideAll()
                } label: {
                    Label("다시 가리기", systemImage: "arrow.counterclockwise")
                }
                .disabled(controller.revealedCount == 0)
                .help("확인한 곳을 모두 다시 가리기 (⇧R)")
            }

            Button { showInspector.toggle() } label: {
                Label("정리", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help("정리 패널 (⌥⌘I)")

            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Button(controller.isBookmarked ? "이 페이지 책갈피 지우기" : "이 페이지 책갈피") {
                controller.toggleBookmark()
            }
            Menu("집중 타이머") {
                ForEach([15, 25, 50], id: \.self) { m in
                    Button("\(m)분 집중") { controller.startFocus(minutes: m) }
                }
            }
            Menu("필기 페이지 넣기") {
                ForEach(NotePaper.Style.allCases) { style in
                    Button {
                        controller.insertNotePage(style)
                    } label: {
                        Label(style.label, systemImage: style.symbol)
                    }
                }
                Divider()
                Button("이 필기 페이지 삭제", role: .destructive) {
                    controller.deleteCurrentNotePage()
                }
                .disabled(!controller.isNotePage(controller.currentPage))
            }
            Divider()
            Toggle("페이지 미리보기", isOn: $showThumbs)
            Toggle("야간 모드", isOn: $controller.nightMode)
            Toggle("두 쪽씩 보기", isOn: $controller.twoUp)
            if study.subjectStages {
                SubjectPicker(subject: Binding(
                    get: { store.subject(ofDoc: controller.docID) },
                    set: { store.setSubject($0, forDoc: controller.docID) }
                ))
            }
            Divider()
            Button("카드 후보 보기…") { controller.openSuggestions() }
            if controller.pageWithoutText {
                Button("글자 인식하기 (스캔본)") { app.recognizeText(controller) }
            }
            Divider()
            Button("학습 노트 내보내기 (Markdown)…") { app.exportNotes(docID: controller.docID) }
            Button("이 문서 카드 내보내기 (Anki CSV)…") { app.exportCards(docID: controller.docID) }
            if let record = Store.shared.document(controller.docID) {
                Button("필기 포함 PDF로 저장…") { app.exportAnnotatedPDF(record) }
                if record.isImported {
                    Divider()
                    Button("원본 파일 보기") { app.revealSource(record) }
                    Button("원본에서 다시 가져오기…") { app.reimport(record) }
                }
            }
        } label: {
            Label("더 보기", systemImage: "ellipsis.circle")
        }
        .help("책갈피, 집중 타이머, 필기 페이지, 보기 방식, 카드 후보, 내보내기")
    }
}


struct SourceChangedBanner: View {
    /// Keynote·Pages·Numbers 원본: 다시 가져오지 않고 PDF 로 내보내라고 안내한다
    var exportsAsPDF = false
    let onReimport: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(Color.accentColor)
            Text(exportsAsPDF
                 ? "원본 파일이 바뀌었어요. 원래 앱에서 PDF로 다시 내보낸 다음 열어 주세요."
                 : "원본 파일이 바뀌었어요. 다시 가져오면 필기는 같은 페이지로 옮겨져요.")
                .font(.callout)
            Spacer()
            Button(exportsAsPDF ? "방법 보기" : "다시 가져오기", action: onReimport)
                .controlSize(.small)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("닫기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.1))
    }
}

// MARK: - 도구 선택

/// 도구 고르기: 지금 도구만 보이고, 누르면 여섯 가지가 단축키와 함께 나온다
struct ToolMenu: View {
    @ObservedObject var controller: ReaderController

    var body: some View {
        Menu {
            Picker("도구", selection: $controller.tool) {
                ForEach(Tool.allCases) { t in
                    Label("\(t.label)   \(t.key)", systemImage: t.symbol).tag(t)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(controller.tool.label, systemImage: controller.tool.symbol)
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("도구: \(controller.tool.label) (\(controller.tool.key))\n\(controller.tool.help)")
    }
}

struct MarkPicker: View {
    @ObservedObject var controller: ReaderController

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Mark.allCases) { m in
                let selected = controller.mark == m
                Button {
                    controller.mark = m
                    controller.tool = .highlight
                } label: {
                    Circle()
                        .fill(m.color)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 1))
                        .overlay {
                            if m.makesCard {
                                Image(systemName: "plus")
                                    .font(.system(size: 8, weight: .heavy))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(m.label) (\(m.shortcut))\n\(m.hint)")
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - 일반 펜 팔레트

struct PenPalette: View {
    @ObservedObject private var pen = PenSettings.shared

    var body: some View {
        HStack(spacing: 10) {
            // 색
            HStack(spacing: 2) {
                ForEach(Array(PenSettings.palette.enumerated()), id: \.offset) { i, item in
                    ColorDot(color: Color(nsColor: item.color), selected: pen.colorIndex == i) {
                        pen.colorIndex = i
                    }
                    .help("\(item.name) (\(i + 1))")
                }
                CustomColorDot(color: pen.customColor, selected: pen.colorIndex == -1) {
                    ColorPanelBridge.shared.open()
                }
                .help("사용자 지정 색")
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))

            // 굵기 · 마커
            HStack(spacing: 2) {
                ForEach(PenWidth.allCases) { w in
                    let selected = pen.width == w
                    Button {
                        pen.width = w
                    } label: {
                        Circle()
                            .fill(selected ? Color.white : Color.primary)
                            .frame(width: w.dot, height: w.dot)
                            .frame(width: 28, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(w.label) ([ ])")
                }
                Button {
                    pen.marker.toggle()
                } label: {
                    Image(systemName: "paintbrush.pointed")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 24)
                        .foregroundStyle(pen.marker ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 6).fill(pen.marker ? Color.accentColor : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("마커 (M)")
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))

            Menu {
                Toggle("태블릿 펜으로 바로 필기", isOn: $pen.stylusAutoPen)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("펜 설정")
        }
    }
}

/// 팔레트 색 점 — 어두운 툴바에서도 검정이 보이도록 테두리를 두르고, 선택은 강조색 고리로
struct ColorDot: View {
    let color: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 사용자 지정 색 — 무지개 고리 안에 현재 색. 누르면 macOS 색상 패널이 열린다
struct CustomColorDot: View {
    let color: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                                        center: .center),
                        lineWidth: 2.5)
                Circle()
                    .fill(color)
                    .padding(3.5)
            }
            .frame(width: 16, height: 16)
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
            .frame(width: 26, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// NSColorPanel 과 펜 설정을 잇는다 (SwiftUI ColorPicker 는 툴바 안에서 크기가 커져 쓰지 않는다)
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()

    func open() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = NSColor(PenSettings.shared.customColor)
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.isContinuous = true
        panel.orderFront(nil)
        PenSettings.shared.colorIndex = -1
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        PenSettings.shared.customColor = Color(nsColor: sender.color)
        PenSettings.shared.colorIndex = -1
    }
}

// MARK: - 하단 상태

struct StatusPill: View {
    @ObservedObject var controller: ReaderController
    @ObservedObject private var pen = PenSettings.shared

    var body: some View {
        let text = message
        if let text {
            Text(text)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(.primary)
                .background(Color(nsColor: .textBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15)))
                .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
                .transition(.opacity)
        }
    }

    private var message: String? {
        if let e = controller.saveError { return "⚠︎ \(e)" }
        if let s = controller.searchStatus { return "\(s)    ↩ 누르면 다음 결과" }
        if controller.recallMode {
            let hidden = controller.hiddenCount
            let shown = controller.revealedCount
            if hidden + shown == 0 { return "가릴 곳이 아직 없어요. 칠하면 바로 가려져요" }
            if hidden == 0 { return "다 확인했어요. ⇧R로 다시 가리거나 R로 끄세요" }
            return "가려진 곳 \(hidden)개, 확인한 곳 \(shown)개"
        }
        switch controller.tool {
        case .highlight: return "\(controller.mark.label) 형광펜"
        case .occlusion: return "가릴 부분을 드래그하세요"
        case .question: return "질문을 남길 곳을 클릭하세요"
        case .problem:
            return controller.solutionTarget != nil
                ? "풀이·해설 부분을 드래그하세요 (다른 페이지여도 돼요, Esc는 건너뛰기)"
                : "문제 하나를 드래그해서 잡으세요"
        case .pen:
            return "\(pen.marker ? "마커" : "펜"), \(pen.colorName), \(pen.width.label)"
        case .eraser: return "지우개 (실수했으면 ⌘Z)"
        case .select: return nil
        }
    }
}

// MARK: - 집중 타이머

/// 집중 타이머가 돌거나 쉬는 중일 때만 남은 시간을 보여 준다. 누르면 멈춘다.
struct RunningTimerView: View {
    @ObservedObject var clock: ReadingClock
    let stop: () -> Void
    let stopBreak: () -> Void

    var body: some View {
        if let end = clock.focusEnd {
            let remain = max(0, Int(end.timeIntervalSince(clock.now)))
            Button { stop() } label: {
                Label(String(format: "%02d:%02d", remain / 60, remain % 60), systemImage: "timer")
                    .monospacedDigit()
                    .labelStyle(.titleAndIcon)
            }
            .help("집중 중이에요. 누르면 멈춰요")
        } else if let end = clock.breakEnd {
            let remain = max(0, Int(end.timeIntervalSince(clock.now)))
            Button { stopBreak() } label: {
                Label("쉬는 중 " + String(format: "%02d:%02d", remain / 60, remain % 60), systemImage: "cup.and.saucer")
                    .monospacedDigit()
                    .labelStyle(.titleAndIcon)
            }
            .help("화면에서 눈을 떼고 쉬어 보세요. 누르면 쉬는 시간을 끝내요")
        }
    }
}

// MARK: - 질문 시트

struct QuestionSheet: View {
    let isEditing: Bool
    let onSave: (String, String, QuestionShape) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var question: String
    @State private var answer: String
    @State private var kind: QuestionShapeKind
    @State private var rubricText: String
    @State private var stepsText: String

    init(question: String = "", answer: String = "", rubric: [String]? = nil, steps: [String]? = nil,
         isEditing: Bool = false, onDelete: (() -> Void)? = nil,
         onSave: @escaping (String, String, QuestionShape) -> Void) {
        self.isEditing = isEditing
        self.onSave = onSave
        self.onDelete = onDelete
        _question = State(initialValue: question)
        _answer = State(initialValue: answer)
        _kind = State(initialValue: steps != nil ? .sequence : (rubric != nil ? .essay : .plain))
        _rubricText = State(initialValue: (rubric ?? []).joined(separator: "\n"))
        _stepsText = State(initialValue: (steps ?? []).joined(separator: "\n"))
    }

    private var steps: [String] { SequenceCheck.steps(from: stepsText) }

    private var shape: QuestionShape {
        switch kind {
        case .plain: return .plain
        case .essay: return .essay(rubric: nonEmptyLines(rubricText))
        case .sequence: return .sequence(steps: steps)
        }
    }

    /// 순서 카드의 답은 단계를 줄마다 적은 것 (PDF 메모와 예전 앱에서도 읽히게)
    private var savedAnswer: String {
        kind == .sequence ? steps.joined(separator: "\n") : answer
    }

    private let prompts = [
        "왜 이렇게 될까?", "이게 성립하지 않으면 어떻게 될까?", "앞에서 배운 것과 어떻게 연결될까?",
        "이걸 한 문장으로 설명하면?", "반례는 뭐가 있을까?",
    ]

    private var hasAnswer: Bool { !savedAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var canSave: Bool {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch kind {
        case .plain: return true
        case .essay: return hasAnswer && !nonEmptyLines(rubricText).isEmpty
        case .sequence: return steps.count >= 2
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isEditing ? "카드 고치기" : "질문 남기기").font(.title3.bold())
                Spacer()
                Picker("모양", selection: $kind) {
                    ForEach(QuestionShapeKind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Text(kind == .plain ? "궁금한 걸 질문으로 적고 내 생각으로 답해 보세요." : kind.help)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("질문", text: $question,
                      prompt: Text(kind == .sequence ? "예: 가스 용접 작업 순서는?" : "예: 왜 이 조건이 꼭 필요할까?"))
                .textFieldStyle(.roundedBorder)

            if !isEditing && kind == .plain {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(prompts, id: \.self) { p in
                            Button(p) { question = p }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }

            if kind != .sequence {
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind == .essay ? "모범 답안" : "내 답 (비워 두면 메모로만 남아요)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $answer)
                        .font(.body)
                        .frame(height: 96)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }
            if kind == .essay {
                VStack(alignment: .leading, spacing: 4) {
                    Text("채점 기준: 답에 꼭 들어가야 할 요소를 한 줄에 하나씩 (다른 표현은 / 로)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $rubricText)
                        .font(.body)
                        .frame(height: 80)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }
            if kind == .sequence {
                VStack(alignment: .leading, spacing: 4) {
                    Text("단계를 맞는 순서대로 한 줄에 하나씩 (앞의 번호는 빼도 돼요) · \(steps.count)단계")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $stepsText)
                        .font(.body)
                        .frame(height: 120)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }

            HStack {
                if let onDelete {
                    Button("삭제", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "저장" : (hasAnswer ? "카드 만들기" : "메모 저장")) {
                    onSave(question, savedAnswer, shape)
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
            }
            if isEditing {
                Text("질문은 페이지에서 끌어서 옮길 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(22)
        .frame(width: 500)
    }
}

// MARK: - 집중 세션 종료

struct SessionEndSheet: View {
    @ObservedObject var controller: ReaderController
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let made = controller.sessionCards.filter { !$0.isSuspended }
        let madeIDs = Set(made.map(\.id))
        let due = Store.shared.dueCards(docID: controller.docID).filter { !madeIDs.contains($0.id) }
        let ids = made.map(\.id) + due.map(\.id)

        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text("집중 시간 끝!").font(.title2.bold())
            Text("수고했어요. 방금 본 내용 바로 떠올려 볼까요?\n이번에 만든 카드 \(made.count)장, 이 문서 복습 \(due.count)장이 있어요.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            HStack {
                Button("계속 읽기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("\(controller.breakMinutes)분 쉬기") {
                    controller.startBreak()
                    dismiss()
                }
                .help("집중한 시간의 4분의 1쯤 정해 두고 쉬면 덜 지쳐요")
                Button("퀴즈 풀기 (\(ids.count))") {
                    dismiss()
                    app.startReview(docID: controller.docID, cardIDs: ids, title: "\(controller.title) 퀴즈")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(ids.isEmpty)
            }
        }
        .padding(28)
        .frame(width: 480)
    }
}

// MARK: - 쉬는 시간 끝

struct BreakOverSheet: View {
    @ObservedObject var controller: ReaderController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let minutes = controller.clock.focusMinutes
        VStack(spacing: 16) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 40))
                .foregroundStyle(.brown)
            Text("쉬는 시간 끝").font(.title2.bold())
            Text("다시 \(minutes)분 집중해 볼까요?")
                .foregroundStyle(.secondary)
            HStack {
                Button("그만하기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("\(minutes)분 집중 시작") {
                    controller.startFocus(minutes: minutes)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 400)
    }
}

// MARK: - 위쪽 배너

/// 오랜만에 연 문서: 다시 읽기 전에 먼저 떠올려 보게 한다
struct PretestBanner: View {
    let offer: ReaderController.PretestOffer
    let onStart: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "brain.head.profile")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("읽기 전에 먼저 떠올려 볼까요?").font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(buttonTitle, action: onStart)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("그냥 읽기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }

    private var detail: String {
        switch offer {
        case .due(let n):
            return "이 문서에 복습할 카드 \(n)장이 있어요. 다시 읽기 전에 풀어 보면 더 오래 남아요."
        case .warmup(let ids):
            return "지난번에 읽은 곳 카드 \(ids.count)장으로 몸풀기 퀴즈를 내 드릴게요. 복습 일정은 바뀌지 않아요."
        }
    }

    private var buttonTitle: String {
        if case .due = offer { return "먼저 풀기" }
        return "몸풀기 퀴즈"
    }
}

/// 글자 없는 페이지(스캔본): 글자를 인식하면 형광펜·검색·빈칸 카드가 된다
struct TextRecognitionBanner: View {
    let onStart: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.viewfinder")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("이 페이지에는 글자가 없어요").font(.callout.weight(.semibold))
                Text("스캔본 같아요. 글자를 인식하면 형광펜, 검색, 빈칸 카드를 쓸 수 있어요. 바꾸기 전 파일은 따로 백업해 둬요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("글자 인식하기", action: onStart)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("이 문서에서는 다시 묻지 않기 (더 보기 메뉴에서 언제든 할 수 있어요)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
    }
}

// MARK: - 덮개

/// '내 말로 한 줄'을 쓰는 동안 페이지를 덮는다 — 보면서 정리하면 아는 느낌만 생긴다
struct CoverView: View {
    let onDone: () -> Void
    let onPeek: () -> Void

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            VStack(spacing: 14) {
                Image(systemName: "eye.slash.circle")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                Text("페이지를 덮어 뒀어요").font(.title2.bold())
                Text("보지 말고 떠올려서 오른쪽 '내 말로 한 줄'에 써 보세요.\n다 쓰면 이 페이지에서 칠한 것과 비교해 볼게요.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                HStack(spacing: 10) {
                    Button("덮개 치우기", action: onPeek)
                    Button("다 썼어요", action: onDone)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                }
                .controlSize(.large)
                .padding(.top, 4)
                Text("⌘↩ 를 눌러도 돼요")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(40)
        }
        .transition(.opacity)
    }
}

// MARK: - 아래쪽 안내

/// 화면 아래 잠깐 뜨는 안내
struct CoachBubble: View {
    let note: ReaderController.CoachNote
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.borderless)
            .help("닫기")
        }
        .padding(12)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.45)))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var symbol: String {
        switch note {
        case .longCloze: return "scissors"
        case .dense: return "highlighter"
        case .noText: return "text.viewfinder"
        case .recallSaved: return "checkmark.circle.fill"
        case .suggestionsAdded: return "rectangle.stack.badge.plus"
        }
    }

    private var tint: Color {
        switch note {
        case .recallSaved, .suggestionsAdded: return .green
        default: return .orange
        }
    }

    private var title: String {
        switch note {
        case .longCloze: return "빈칸이 길어요"
        case .dense(let p): return "이 페이지의 \(p)%쯤 칠했어요"
        case .noText: return "이 페이지에는 칠할 글자가 없어요"
        case .recallSaved(let next): return next.map { "다음 복습: \($0) 뒤" } ?? "곧 다시 나와요"
        case .suggestionsAdded(let n): return "빈칸 카드 \(n)장을 만들었어요"
        }
    }

    private var detail: String? {
        switch note {
        case .longCloze:
            return "문장을 통째로 외우기보다 꼭 기억할 낱말만 칠하면 떠올리기 좋은 카드가 돼요. 마음에 안 들면 ⌘Z로 되돌리세요."
        case .dense:
            return "다 칠하면 정작 중요한 게 안 보여요. 꼭 기억할 것만 핵심(1)이나 정의(2)로 칠하고, 나머지는 그냥 읽어도 돼요."
        case .noText:
            return "스캔본이라 글자가 없어요. 더 보기(…) 메뉴의 '글자 인식하기'를 쓰거나, 가리개(O)로 덮어서 카드를 만드세요."
        case .recallSaved:
            return nil
        case .suggestionsAdded:
            return "직접 칠한 것처럼 형광펜이 들어갔어요. 마음에 안 들면 ⌘Z로 한 번에 되돌려요."
        }
    }
}

/// 가리기 모드에서 가림막을 열었을 때: 떠올렸는지 고르면 복습 한 번으로 친다
struct RecallPromptBar: View {
    let onForgot: () -> Void
    let onRemembered: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("떠올렸나요?").font(.callout.weight(.semibold))
            Button(action: onForgot) {
                Text("몰랐어요").frame(minWidth: 64)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            Button(action: onRemembered) {
                Text("기억났어요").frame(minWidth: 64)
            }
            .buttonStyle(.bordered)
            .tint(.green)
            Button("넘어가기", action: onSkip)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .textBackgroundColor), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15)))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .help("고르면 복습 일정과 공부 기록에 들어가요. 실수했으면 ⌘Z")
    }
}

// MARK: - 덮고 쓴 뒤 비교

struct RecallCheckSheet: View {
    let check: ReaderController.RecallCheck
    /// (떠올린 카드, 놓친 것 바로 풀기)
    let onFinish: (Set<UUID>, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var remembered: Set<UUID> = []

    var body: some View {
        let missed = check.cards.count - remembered.count
        VStack(alignment: .leading, spacing: 14) {
            Text("떠올린 것 확인하기").font(.title3.bold())
            Text("p.\(check.page + 1)에서 칠한 것들이에요. 방금 쓴 글에 들어 있던 것만 체크하세요.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !check.summary.isEmpty {
                Text(check.summary)
                    .font(.callout)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(check.cards) { card in
                        Toggle(isOn: binding(card.id)) {
                            Text(card.summary).lineLimit(3)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
            HStack {
                Text(missed == 0 ? "다 떠올렸어요!" : "놓친 것 \(missed)개")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(missed == 0 ? Color.green : Color.orange)
                Spacer()
                Button("닫기") {
                    onFinish(remembered, false)
                    dismiss()
                }
                .keyboardShortcut(missed == 0 ? KeyboardShortcut.defaultAction : KeyboardShortcut.cancelAction)
                if missed > 0 {
                    Button("놓친 \(missed)개 바로 풀기") {
                        onFinish(remembered, true)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            Text("다 쓴 다음 확인하면 무엇을 놓쳤는지 알 수 있어요. 일정은 바뀌지 않고 공부 기록에만 남아요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(22)
        .frame(width: 460)
    }

    private func binding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { remembered.contains(id) },
            set: { on in
                if on { remembered.insert(id) } else { remembered.remove(id) }
            }
        )
    }
}
