import EngramCore
import EngramLibrary
import EngramViews
import SwiftUI

/// iPhone: 복습, 틀린 문제 다시 풀기, 오늘 할 일만 한다. PDF 칠하기와 카드 만들기는 iPad·맥에서 하고 iCloud 로 받는다.
struct PhoneRootView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var settings: StudySettings
    @EnvironmentObject private var route: AppRoute
    @EnvironmentObject private var focus: FocusFilter

    enum Tab: Hashable {
        case today, review, mistakes, settings
    }

    @State private var tab: Tab = .today
    @State private var quick: QuickReview?
    @State private var cram: PadCram?
    @State private var surveying = false
    /// 다른 데서 복습을 마치면 복습 탭을 새로 채운다
    @State private var reviewEpoch = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                PhoneTodayView(start: startQuick, showTab: { tab = $0 }, cram: { cram = PadCram(cardIDs: $0, title: $1) })
            }
            .tabItem { Label("오늘", systemImage: "sun.max") }
            .tag(Tab.today)

            NavigationStack {
                PadReviewView()
                    .id(reviewEpoch)
            }
            .tabItem { Label("복습", systemImage: "rectangle.stack") }
            .badge(store.dueCards(scope: focus.scope(in: store)).count)
            .tag(Tab.review)

            NavigationStack {
                PadReviewView(mode: .mistakes)
                    .id(reviewEpoch)
            }
            .tabItem { Label("틀린 문제", systemImage: "exclamationmark.arrow.triangle.2.circlepath") }
            .tag(Tab.mistakes)

            PadSettingsView(inTab: true)
                .tabItem { Label("설정", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .fullScreenCover(item: $quick, onDismiss: { reviewEpoch += 1 }) { q in
            NavigationStack {
                PadReviewView(limit: q.cards)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("닫기") { quick = nil } }
                    }
            }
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
        .onAppear {
            if !settings.profileAsked { surveying = true }
            handle(route.pending)
        }
        .onReceive(route.$pending) { handle($0) }
    }

    private func startQuick(minutes: Int) {
        let snapshot = store.todaySnapshot(scope: focus.scope(in: store))
        quick = QuickReview(minutes: minutes, cards: max(1, snapshot.cards(forMinutes: minutes)))
    }

    private func handle(_ link: EngramLink?) {
        guard let link else { return }
        route.pending = nil
        switch link {
        case .review(let minutes):
            if let minutes {
                tab = .today
                startQuick(minutes: minutes)
            } else {
                tab = .review
            }
        case .mistakes:
            tab = .mistakes
        case .today:
            tab = .today
        }
    }
}

/// 정한 시간만큼 복습
struct QuickReview: Identifiable {
    let id = UUID()
    let minutes: Int
    let cards: Int
}

/// 오늘: 복습할 장수와 시간, 10분 복습, 다가오는 시험, 틀린 문제, 공부 기록
struct PhoneTodayView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var settings: StudySettings
    @EnvironmentObject private var sync: CloudSync
    @EnvironmentObject private var focus: FocusFilter

    let start: (Int) -> Void
    let showTab: (PhoneRootView.Tab) -> Void
    let cram: ([UUID], String) -> Void

    var body: some View {
        let now = Date()
        let today = store.todaySnapshot(now: now, scope: focus.scope(in: store))
        List {
            if let label = focus.label(in: store) {
                Section {
                    Label("집중 모드: \(label) 폴더만 복습해요", systemImage: "moon.circle")
                        .font(.callout)
                        .foregroundStyle(.indigo)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(today.headline)
                        .font(.largeTitle.weight(.bold))
                    Text(today.detail(now: now))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    goal(done: store.reviewedToday)
                        .padding(.top, 6)
                }
                .padding(.vertical, 6)
                if today.due > 0 {
                    Button {
                        start(10)
                    } label: {
                        Label(today.minutes > 10 ? "10분 복습 (\(today.cards(forMinutes: 10))장)" : "지금 복습 (약 \(today.minutes)분)",
                              systemImage: "timer")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .listRowSeparator(.hidden)
                    if today.minutes > 10 {
                        Button("모두 복습하기") { showTab(.review) }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            if !today.exams.isEmpty {
                Section("다가오는 시험") {
                    ForEach(today.exams, id: \.name) { exam in
                        LabeledContent(exam.name) {
                            Text(dday(exam.days(from: now)))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(exam.days(from: now) <= 7 ? Color.red : Color.primary)
                        }
                    }
                }
            }
            Section {
                Button {
                    showTab(.mistakes)
                } label: {
                    LabeledContent {
                        Text(today.mistakes > 0 ? "\(today.mistakes)문제" : "없음")
                    } label: {
                        Label("두 번 이상 틀린 문제", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    }
                }
                .foregroundStyle(.primary)
                NavigationLink {
                    PadCalendarScreen(onCram: cram)
                } label: {
                    Label("공부 기록", systemImage: "calendar")
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text(footer)
            }
        }
        .navigationTitle(now.formatted(.dateTime.month().day().weekday(.wide)))
        .refreshable { sync.syncNow() }
    }

    private var footer: String {
        if store.realCards.isEmpty {
            return sync.enabled
                ? "iPad나 맥에서 PDF를 칠해 카드를 만들면 iCloud로 여기에 와요."
                : "iPhone에서는 복습만 해요. iPad나 맥에서 만든 카드를 받으려면 설정에서 iCloud를 켜세요."
        }
        return "PDF 칠하기와 카드 만들기는 iPad·맥에서 해요. 아래로 당기면 iCloud로 새로 맞춰요."
    }

    private func dday(_ days: Int) -> String {
        days == 0 ? "D-DAY" : "D-\(days)"
    }

    private func goal(done: Int) -> some View {
        let target = max(1, settings.dailyGoal)
        return VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(min(done, target)), total: Double(target))
                .tint(done >= target ? .green : .accentColor)
            Text(done >= target ? "오늘 목표 \(target)장을 채웠어요" : "오늘 \(done) / \(target)장")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
