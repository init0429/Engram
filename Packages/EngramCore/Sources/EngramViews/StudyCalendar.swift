import EngramCore
import EngramLibrary
import SwiftUI

/// 공부 기록 달력. 칸을 누르면 그날 무엇을 했는지 보고, 그날 본 카드를 다시 풀 수 있다.
public struct StudyCalendar: View {
    let weeks: Int
    /// 그날 본 카드를 몰아서 다시 푼다 (앱마다 복습 화면을 여는 법이 다르다)
    let onCram: ([UUID], String) -> Void
    @EnvironmentObject var store: Store
    @ObservedObject private var settings = StudySettings.shared
    @State private var metric: Metric = .reviews
    @State private var selected: Date?

    enum Metric: String, CaseIterable, Identifiable {
        case reviews, time
        var id: String { rawValue }
        var label: String { self == .reviews ? "복습한 카드" : "읽은 시간" }
    }

    private let cell: CGFloat = 13
    private let gap: CGFloat = 3

    public init(weeks: Int, onCram: @escaping ([UUID], String) -> Void) {
        self.weeks = weeks
        self.onCram = onCram
    }

    public var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let offset = (cal.component(.weekday, from: today) - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -((weeks - 1) * 7 + offset), to: today) ?? today

        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(alignment: .top, spacing: 6) {
                weekdayLabels(cal)
                VStack(alignment: .leading, spacing: 4) {
                    monthLabels(cal, start: start)
                    HStack(spacing: gap) {
                        ForEach(0..<weeks, id: \.self) { w in
                            VStack(spacing: gap) {
                                ForEach(0..<7, id: \.self) { d in
                                    let date = cal.date(byAdding: .day, value: w * 7 + d, to: start) ?? start
                                    dayCell(date, today: today)
                                }
                            }
                        }
                    }
                }
            }
            footer
            if let day = selected {
                DayDetail(day: day, onCram: onCram) { selected = nil }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    // MARK: 머리·꼬리

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("공부 기록").font(.title3.bold())
            Text("칸을 누르면 그날 기록을 볼 수 있어요")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Picker("보기", selection: $metric) {
                ForEach(Metric.allCases) { m in Text(m.label).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            summary("연속", "\(store.streak)일", "flame")
                .help("복습이나 떠올리기를 한 날을 세요. 일주일에 하루는 쉬어도 이어져요.")
            summary("최장", "\(store.longestStreak)일", "trophy")
            summary("최근 7일", weekText, "calendar")
            if settings.dailyGoal > 0, metric == .reviews {
                summary("목표 달성", "\(goalDays)일", "checkmark.seal")
                    .help("하루 \(settings.dailyGoal)장 목표를 채운 날 (최근 \(weeks)주)")
            }
            Spacer()
            HStack(spacing: 3) {
                Text("적음").font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(color(level))
                        .frame(width: 10, height: 10)
                }
                Text("많음").font(.caption2).foregroundStyle(.secondary)
            }
            .help(legendHelp)
        }
    }

    private func summary(_ label: String, _ value: String, _ symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.caption)
    }

    private var weekText: String {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var total = 0.0
        for i in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: -i, to: today) else { continue }
            total += value(on: day)
        }
        return metric == .reviews ? "\(Int(total))장" : formatDuration(total * 60)
    }

    private var goalDays: Int {
        let goal = settings.dailyGoal
        guard goal > 0 else { return 0 }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let from = cal.date(byAdding: .day, value: -(weeks * 7), to: today) else { return 0 }
        return store.activity.reduce(0) { n, entry in
            guard entry.value >= goal, let day = Store.date(fromKey: entry.key), day >= from else { return n }
            return n + 1
        }
    }

    private var legendHelp: String {
        if metric == .time { return "15분, 30분, 1시간 기준" }
        let goal = settings.dailyGoal
        return goal > 0 ? "하루 목표 \(goal)장 기준. 가장 진한 칸은 목표를 채운 날이에요." : "10장, 30장, 60장 기준"
    }

    // MARK: 칸

    private func weekdayLabels(_ cal: Calendar) -> some View {
        VStack(alignment: .trailing, spacing: gap) {
            Text(" ").font(.system(size: 9)).frame(height: 14)
            ForEach(0..<7, id: \.self) { d in
                let symbols = cal.veryShortWeekdaySymbols
                let index = (cal.firstWeekday - 1 + d) % 7
                Text(d % 2 == 1 ? symbols[index] : " ")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .frame(height: cell)
            }
        }
    }

    private func monthLabels(_ cal: Calendar, start: Date) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<weeks, id: \.self) { w in
                let first = cal.date(byAdding: .day, value: w * 7, to: start) ?? start
                let previous = cal.date(byAdding: .day, value: (w - 1) * 7, to: start) ?? start
                if w == 0 || cal.component(.month, from: first) != cal.component(.month, from: previous) {
                    Text("\(cal.component(.month, from: first))월")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: CGFloat(w) * (cell + gap))
                }
            }
        }
        .frame(width: CGFloat(weeks) * (cell + gap), height: 14, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder
    private func dayCell(_ date: Date, today: Date) -> some View {
        let future = date > today
        let level = future ? -1 : intensity(value(on: date))
        let isSelected = selected.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        let isToday = Calendar.current.isDate(date, inSameDayAs: today)
        RoundedRectangle(cornerRadius: 2.5)
            .fill(future ? Color.clear : color(level))
            .frame(width: cell, height: cell)
            .overlay(
                RoundedRectangle(cornerRadius: 2.5)
                    .strokeBorder(isSelected ? Color.primary : (isToday ? Color.accentColor : Color.clear),
                                  lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard !future else { return }
                selected = isSelected ? nil : date
            }
            .help(future ? "" : tooltip(date))
    }

    private func value(on date: Date) -> Double {
        let key = Store.dayKey(date)
        switch metric {
        case .reviews: return Double(store.activity[key] ?? 0)
        case .time: return (store.studySeconds[key] ?? 0) / 60
        }
    }

    private func intensity(_ v: Double) -> Int {
        guard v > 0 else { return 0 }
        if metric == .time {
            return v < 15 ? 1 : (v < 30 ? 2 : (v < 60 ? 3 : 4))
        }
        let goal = Double(settings.dailyGoal)
        if goal > 0 {
            let ratio = v / goal
            return ratio < 0.34 ? 1 : (ratio < 0.67 ? 2 : (ratio < 1 ? 3 : 4))
        }
        return v < 10 ? 1 : (v < 30 ? 2 : (v < 60 ? 3 : 4))
    }

    private func color(_ level: Int) -> Color {
        switch level {
        case 0: return Color.primary.opacity(0.07)
        case 1: return Color.accentColor.opacity(0.3)
        case 2: return Color.accentColor.opacity(0.5)
        case 3: return Color.accentColor.opacity(0.72)
        default: return Color.accentColor
        }
    }

    private func tooltip(_ date: Date) -> String {
        let key = Store.dayKey(date)
        let reviews = store.activity[key] ?? 0
        let seconds = store.studySeconds[key] ?? 0
        let day = date.formatted(.dateTime.month().day().weekday(.abbreviated))
        return "\(day)  복습 \(reviews)장, 읽은 시간 \(formatDuration(seconds))"
    }
}

// MARK: - 하루 기록

struct DayDetail: View {
    let day: Date
    let onCram: ([UUID], String) -> Void
    let onClose: () -> Void
    @EnvironmentObject var store: Store
    @ObservedObject private var settings = StudySettings.shared

    var body: some View {
        let key = Store.dayKey(day)
        let events = store.events(on: day)
        let count = store.activity[key] ?? 0
        let seconds = store.studySeconds[key] ?? 0
        let wrong = events.filter { $0.rating == Rating.again.rawValue }
        let correctRate: Double? = events.isEmpty ? nil : Double(events.count - wrong.count) / Double(events.count)
        let thinking = events.reduce(0.0) { $0 + $1.seconds }
        let cardIDs = unique(events.map(\.cardID)).filter { store.card(id: $0) != nil }
        let wrongIDs = unique(wrong.map(\.cardID)).filter { store.card(id: $0) != nil }

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(day.formatted(.dateTime.year().month().day().weekday(.wide)))
                    .font(.headline)
                if settings.dailyGoal > 0, count >= settings.dailyGoal {
                    Label("목표 달성", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("닫기")
                    .accessibilityLabel("닫기")
            }

            if count == 0 && seconds < 1 {
                Text("이날은 공부 기록이 없어요.")
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 24) {
                    figure("\(count)장", "복습")
                    if let correctRate { figure("\(Int((correctRate * 100).rounded()))%", "맞힌 비율") }
                    if !events.isEmpty { figure(formatDuration(thinking), "떠올린 시간") }
                    figure(formatDuration(seconds), "읽은 시간")
                }

                if events.isEmpty && count > 0 {
                    Text("이날은 자세한 기록이 남아 있지 않아요. (기록 기능이 생기기 전이에요)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !events.isEmpty {
                    documentList(events)
                    HStack {
                        Button {
                            onCram(cardIDs, "\(shortDay) 복습 다시 풀기")
                        } label: {
                            Label("이날 본 카드 다시 풀기 (\(cardIDs.count))", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(cardIDs.isEmpty)
                        Button {
                            onCram(wrongIDs, "\(shortDay) 틀린 카드")
                        } label: {
                            Label("틀린 카드만 (\(wrongIDs.count))", systemImage: "xmark.circle")
                        }
                        .disabled(wrongIDs.isEmpty)
                        Spacer()
                        Text("다시 풀어도 복습 일정은 바뀌지 않아요")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }

    private var shortDay: String {
        day.formatted(.dateTime.month().day())
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private struct DocCount: Identifiable {
        let id: UUID
        let total: Int
        let wrong: Int
    }

    /// 그날 어떤 문서를 얼마나 봤는지
    private func documentList(_ events: [ReviewEvent]) -> some View {
        let groups: [DocCount] = Dictionary(grouping: events, by: { $0.docID })
            .map { entry in
                DocCount(id: entry.key, total: entry.value.count,
                         wrong: entry.value.filter { $0.rating == Rating.again.rawValue }.count)
            }
            .sorted { $0.total > $1.total }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(groups.prefix(6))) { g in
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text(store.document(g.id)?.title ?? "지운 문서")
                        .lineLimit(1)
                    Spacer()
                    Text("\(g.total)장").monospacedDigit()
                    if g.wrong > 0 {
                        Text("틀림 \(g.wrong)")
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                    }
                }
                .font(.callout)
            }
        }
    }

    private func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }
}
