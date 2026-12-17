import AppKit
import Charts
import SwiftUI

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var settings = StudySettings.shared
    @AppStorage("planPromptDismissed") private var planPromptDismissed = false

    var body: some View {
        GeometryReader { geo in
            let width = min(max(geo.size.width - 64, 300), 980)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    greeting
                    comebackBanner
                    stats
                    exams
                    // 한 주가 16pt — 폭에 맞춰 최대 1년까지 보여 준다
                    StudyCalendar(weeks: min(53, max(12, Int((width - 40) / 16)))) { ids, title in
                        app.startCram(cardIDs: ids, title: title)
                    }
                    ReviewForecast(counts: store.forecast(days: 14), newWaiting: store.newWaiting)
                    if !store.reviewLog.isEmpty || !store.predictions.isEmpty {
                        StudyInsights()
                    }
                    if store.documents.isEmpty {
                        emptyState
                    } else {
                        recent
                    }
                    principles(columns: width >= 860 ? 3 : (width >= 540 ? 2 : 1))
                }
                .padding(32)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Engram")
    }

    // MARK: 인사

    private var greeting: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let hello: String
        switch hour {
        case 5..<12: hello = "좋은 아침이에요"
        case 12..<18: hello = "좋은 오후예요"
        default: hello = "좋은 저녁이에요"
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(hello).font(.largeTitle.bold())
            Text(Date().formatted(date: .complete, time: .omitted))
                .foregroundStyle(.secondary)
            planLine
                .padding(.top, 6)
        }
    }

    /// 언제·어디서 할지 정해 둔 계획 (실행 의도). 없으면 한 번 권한다.
    @ViewBuilder
    private var planLine: some View {
        if let plan = settings.planSummary {
            Button {
                app.openSettings(tab: "plan")
            } label: {
                Label("공부 계획: \(plan)", systemImage: "calendar.badge.clock")
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .help("계획 바꾸기")
        } else if !planPromptDismissed && !store.realCards.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.plus")
                    .foregroundStyle(Color.accentColor)
                Text("언제, 어디서 공부할지 정해 두면 꾸준히 하기 쉬워요.")
                    .font(.callout)
                Button("계획 세우기") { app.openSettings(tab: "plan") }
                    .controlSize(.small)
                Button {
                    planPromptDismissed = true
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("다시 보지 않기")
                .accessibilityLabel("계획 안내 다시 보지 않기")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
        }
    }

    // MARK: 복귀 모드

    /// 며칠 쉬고 돌아왔을 때: 밀린 복습을 며칠에 나눠서 낸다고 알린다
    @ViewBuilder
    private var comebackBanner: some View {
        if let plan = settings.comeback, let share = store.comebackShare() {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sunrise")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(plan.daysAway)일 만이에요. 천천히 다시 시작해요")
                        .font(.headline)
                    Text(share > 0
                         ? "밀린 복습 \(plan.backlog)장을 \(plan.days())일에 나눠서, 오늘은 잊었을 것 같은 카드부터 \(share)장만 해요. 그동안 새 카드는 쉬어요."
                         : "오늘 몫을 다 했어요. 남은 복습은 내일 다시 나눠서 내요.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("오늘 다 할래요") { store.endComeback() }
                    .controlSize(.small)
                    .help("나누지 않고 밀린 복습을 지금 다 내요")
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.08)))
        }
    }

    // MARK: 숫자

    private var stats: some View {
        let due = store.dueCount()
        let streak = store.streakInfo()
        let streakNote: String? = streak.days == 0 ? nil : (streak.restUsed ? "이번 주 쉬는 날 씀" : "하루 쉬어도 이어져요")
        return HStack(spacing: 14) {
            DueTile(due: due, minutes: store.minutes(forCards: due),
                    start: { app.startReview() },
                    short: { app.startReview(minutes: 10) })

            GoalTile(done: store.reviewedToday)
            StatTile(value: "\(streak.days)일", label: "연속 학습", symbol: "flame", note: streakNote)
                .help("복습이나 떠올리기를 한 날을 세요. 일주일에 하루는 쉬어도 이어지고, 쉰 날은 세지 않아요.")
            Button {
                app.selection = .cards
            } label: {
                StatTile(value: "\(store.realCards.count)", label: "전체 카드", symbol: "square.stack.3d.up")
            }
            .buttonStyle(.plain)
        }
        .frame(height: 140)
    }

    // MARK: 다가오는 시험

    @ViewBuilder
    private var exams: some View {
        let upcoming = store.folders
            .filter { ($0.daysLeft ?? -1) >= 0 }
            .sorted { ($0.daysLeft ?? 0) < ($1.daysLeft ?? 0) }
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("다가오는 시험").font(.title3.bold())
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(upcoming) { folder in
                            Button {
                                app.selection = .folder(folder.id)
                            } label: {
                                ExamTile(folder: folder, due: store.dueCount(docIDs: store.docIDs(inFolder: folder.id)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: 이어 읽기

    private var recent: some View {
        let docs = store.documents
            .filter { !$0.practice }
            .sorted { ($0.lastOpened ?? $0.addedAt) > ($1.lastOpened ?? $1.addedAt) }
            .prefix(6)
        return VStack(alignment: .leading, spacing: 12) {
            Text("이어서 공부하기").font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                ForEach(Array(docs)) { doc in
                    Button {
                        app.selection = .document(doc.id)
                    } label: {
                        DocTile(doc: doc, due: store.dueCount(docID: doc.id), cards: store.cards(docID: doc.id).count)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyState: some View {
        Button {
            app.presentOpenPanel()
        } label: {
            VStack(spacing: 12) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("PDF, 사진, 문서 파일을 여기로 끌어오거나 눌러서 열어 보세요").font(.headline)
                Text("⌘O").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.secondary)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 원리

    private struct Principle {
        let symbol: String
        let title: String
        let text: String
        /// 근거가 된 연구 (docs/RESEARCH.md 에 자세히)
        let source: String
    }

    private static let principleItems: [Principle] = [
        Principle(symbol: "eye.slash", title: "칠한 곳은 가려 보기",
                  text: "다 읽었으면 R을 눌러 가리고 떠올려 보세요. 다시 읽는 것보다 훨씬 오래 남아요.",
                  source: "Rowland, 2014 · Dunlosky 외, 2013"),
        Principle(symbol: "calendar.badge.clock", title: "복습은 알아서",
                  text: "핵심이랑 정의로 칠한 곳은 카드가 되고, 까먹을 때쯤 다시 나와요. 한 번에 몰아 보는 것보다 나눠 보는 게 오래가요.",
                  source: "Cepeda 외, 2008"),
        Principle(symbol: "text.quote", title: "덮고 한 줄 쓰기",
                  text: "오른쪽 패널에 한 줄 정리를 쓰면 페이지가 덮여요. 보면서 정리하면 아는 느낌만 들기 쉬워요.",
                  source: "Karpicke & Blunt, 2011 · Koriat & Bjork, 2005"),
        Principle(symbol: "questionmark.bubble", title: "헷갈리면 설명해 보기",
                  text: "모르겠음(4)으로 칠한 곳은 정리 패널에서 '설명해 보기'를 눌러 내 말로 설명하는 카드를 만들어요.",
                  source: "Bisra 외, 2018"),
        Principle(symbol: "graduationcap", title: "과목에 맞게 복습",
                  text: "설정에서 과목별 복습을 켜고 문서에 과목을 정하면 수학은 직접 풀고, 국어는 글 순서대로, 외국어는 써 보면서 복습해요. 처음엔 꺼져 있어요.",
                  source: "Rohrer 외, 2019 · Brunmair & Richter, 2019"),
        Principle(symbol: "cup.and.saucer", title: "정해 두고 쉬기",
                  text: "집중 타이머가 끝나면 집중한 시간의 4분의 1쯤 쉬어요. 내키는 대로 쉴 때보다 덜 지쳐요.",
                  source: "Biwer 외, 2023"),
    ]

    private func principles(columns: Int) -> some View {
        let items = Self.principleItems
        let rows: [[Principle]] = stride(from: 0, to: items.count, by: columns).map {
            Array(items[$0..<min($0 + columns, items.count)])
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("이렇게 써 보세요").font(.title3.bold())
                Spacer()
                Button {
                    app.startTutorial()
                } label: {
                    Label("튜토리얼", systemImage: "graduationcap")
                }
                .help("연습용 PDF로 따라 해 보기")
            }
            VStack(spacing: 12) {
                ForEach(rows.indices, id: \.self) { r in
                    // 같은 줄의 타일은 가장 긴 글에 맞춰 높이를 똑같이
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(rows[r], id: \.title) { item in
                            PrincipleTile(symbol: item.symbol, title: item.title, text: item.text, source: item.source)
                        }
                        ForEach(0..<(columns - rows[r].count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - 부품

struct StatTile: View {
    let value: String
    let label: String
    let symbol: String
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))
    }
}

struct DocTile: View {
    let doc: DocumentRecord
    let due: Int
    let cards: Int
    @ObservedObject private var study = StudySettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: doc.importKind.symbol)
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                if let s = doc.activeSubject {
                    Label(s.label, systemImage: s.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(s.color)
                        .padding(.top, 4)
                }
                Spacer()
                if due > 0 {
                    Text("복습 \(due)")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundStyle(Color.accentColor)
                }
            }
            Text(doc.title)
                .font(.headline)
                .lineLimit(2, reservesSpace: true)
            ProgressView(value: doc.progress)
            HStack {
                Text("p.\(doc.lastPage + 1) / \(doc.pageCount)")
                Spacer()
                Text("카드 \(cards)장, \(formatDuration(doc.totalSeconds))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.05)))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct PrincipleTile: View {
    let symbol: String
    let title: String
    let text: String
    let source: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26, height: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Text("근거: \(source)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.035)))
    }
}

/// 복습할 카드 — 얼마나 걸릴지 같이 보여 주고, 시간이 없으면 10분만 할 수 있게
struct DueTile: View {
    let due: Int
    let minutes: Int
    let start: () -> Void
    let short: () -> Void

    var body: some View {
        let active = due > 0
        VStack(alignment: .leading, spacing: 6) {
            Label("복습할 카드", systemImage: "rectangle.stack.fill")
                .font(.callout.weight(.semibold))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(due)")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if active {
                    Text("약 \(minutes)분")
                        .font(.callout.weight(.medium))
                        .opacity(0.85)
                }
            }
            Spacer(minLength: 0)
            if active {
                HStack(spacing: 6) {
                    Button(action: start) {
                        Text("복습 시작")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.95)))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("전체 복습 (⌘⇧R)")
                    if minutes > 10 {
                        Button(action: short) {
                            Text("10분만")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().strokeBorder(Color.white.opacity(0.85)))
                                .foregroundStyle(Color.white)
                        }
                        .buttonStyle(.plain)
                        .help("10분 동안만 풀고 끝내요. 남은 카드는 다음에 해도 돼요")
                    }
                }
            } else {
                Text("오늘은 다 했어요")
                    .font(.caption)
                    .opacity(0.85)
            }
        }
        .foregroundStyle(active ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(active ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.primary.opacity(0.05)))
        )
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {
            if active { start() }
        }
    }
}

/// 오늘 목표까지 얼마나 했는지
struct GoalTile: View {
    let done: Int
    @ObservedObject private var settings = StudySettings.shared

    var body: some View {
        let goal = settings.dailyGoal
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "target").foregroundStyle(.secondary)
                Spacer()
                if goal > 0 {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.1), lineWidth: 4)
                        Circle()
                            .trim(from: 0, to: min(1, Double(done) / Double(goal)))
                            .stroke(done >= goal ? Color.green : Color.accentColor,
                                    style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 26, height: 26)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(done)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if goal > 0 {
                    Text("/ \(goal)")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Text(goal > 0 ? (done >= goal ? "오늘 목표 달성!" : "오늘 복습 목표") : "오늘 복습")
                .font(.caption)
                .foregroundStyle(done >= goal && goal > 0 ? Color.green : Color.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.primary.opacity(0.05)))
        .help("하루 목표는 설정(⌘,)에서 바꿀 수 있어요")
    }
}

/// 시험 D-day 타일
struct ExamTile: View {
    let folder: Folder
    let due: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(folder.color).frame(width: 9, height: 9)
                Text(folder.name).font(.headline).lineLimit(1)
            }
            Text(folder.ddayLabel ?? "")
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundStyle(folder.color)
            Text(due > 0 ? "복습할 카드 \(due)장" : "복습할 카드 없음")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(width: 170, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(folder.color.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(folder.color.opacity(0.3)))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// 앞으로 2주 복습 예보 — 미리 보이면 계획할 수 있다
struct ReviewForecast: View {
    let counts: [Int]
    let newWaiting: Int

    private struct Day: Identifiable {
        let id: Int
        let label: String
        let count: Int
    }

    private var days: [Day] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return counts.enumerated().map { item -> Day in
            let i = item.offset, n = item.element
            let date = cal.date(byAdding: .day, value: i, to: today) ?? today
            let label: String
            switch i {
            case 0: label = "오늘"
            case 1: label = "내일"
            default: label = "\(cal.component(.month, from: date))/\(cal.component(.day, from: date))"
            }
            return Day(id: i, label: label, count: n)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("앞으로 2주").font(.title3.bold())
                Spacer()
                Text("총 \(counts.reduce(0, +))장").font(.callout).foregroundStyle(.secondary)
            }
            Chart(days) { d in
                BarMark(x: .value("날짜", d.label), y: .value("카드", d.count))
                    .foregroundStyle(d.id == 0 ? Color.accentColor : Color.accentColor.opacity(0.45))
                    .cornerRadius(3)
            }
            .chartXAxis {
                // 14개 라벨이 겹치지 않게 오늘·내일과 사흘 간격만 표시
                AxisMarks(values: days.filter { $0.id < 2 || $0.id % 3 == 0 }.map(\.label))
            }
            .frame(height: 112)
            if newWaiting > 0 {
                Text("새 카드 \(newWaiting)장은 하루 한도 때문에 대기 중이에요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
