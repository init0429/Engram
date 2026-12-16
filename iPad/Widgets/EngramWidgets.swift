import EngramCore
import SwiftUI
import WidgetKit

/// 홈·잠금 화면 위젯: 오늘 복습 장수와 예상 시간, 가장 가까운 시험 D-day.
/// 앱이 App Group 폴더에 적어 둔 '오늘 할 일'(TodaySnapshot)을 읽고, 앱을 열지 않아도 때가 된 카드를 더해 센다.
@main
struct EngramWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
    }
}

struct TodayWidget: Widget {
    let kind = "EngramToday"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("오늘 복습")
        .description("복습할 카드 수와 예상 시간, 다가오는 시험을 보여 줘요. 누르면 10분 복습을 시작해요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayEntry: TimelineEntry {
    let date: Date
    /// nil: 앱을 아직 열지 않았거나 App Group 을 정하지 않았다
    let today: TodaySnapshot?
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: Date(), today: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let now = Date()
        let today = TodaySnapshot.load()?.at(now) ?? (context.isPreview ? .sample : nil)
        completion(TodayEntry(date: now, today: today))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        guard let today = TodaySnapshot.load() else {
            completion(Timeline(entries: [TodayEntry(date: now, today: nil)], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        // 다음 카드가 때가 되는 때마다, 그리고 자정마다 숫자를 바꾼다
        let entries = today.timeline(from: now).map { TodayEntry(date: $0, today: today.at($0)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension TodaySnapshot {
    /// 위젯 고르는 화면의 보기
    static var sample: TodaySnapshot {
        let now = Date()
        return TodaySnapshot(made: now, due: 24, newCards: 5, reviewedToday: 12, upcoming: [],
                             exams: [.init(name: "기말고사", date: now.addingTimeInterval(12 * 86_400))],
                             mistakes: 3, secondsPerCard: 14)
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        content
            .widgetURL(EngramLink.review(minutes: 10).url)
            .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
    }

    @ViewBuilder
    private var content: some View {
        if let today = entry.today {
            switch family {
            case .accessoryCircular: circular(today)
            case .accessoryRectangular: rectangular(today)
            case .accessoryInline: inline(today)
            case .systemMedium: medium(today)
            default: small(today)
            }
        } else {
            empty
        }
    }

    // MARK: 홈 화면

    private func small(_ today: TodaySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Engram", systemImage: "rectangle.stack")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            count(today)
            Text(today.detail(now: entry.date))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if let exam = today.exam {
                Text(exam.label(now: entry.date))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(exam.days(from: entry.date) <= 7 ? Color.red : Color.accentColor)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ today: TodaySnapshot) -> some View {
        HStack(alignment: .top, spacing: 16) {
            small(today)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(today.exams.prefix(2), id: \.name) { exam in
                    HStack {
                        Text(exam.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(exam.days(from: entry.date) == 0 ? "D-DAY" : "D-\(exam.days(from: entry.date))")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(exam.days(from: entry.date) <= 7 ? Color.red : Color.primary)
                    }
                    .font(.caption)
                }
                if today.mistakes > 0 {
                    Link(destination: EngramLink.mistakes.url) {
                        Label("틀린 문제 \(today.mistakes)", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if today.due > 0 {
                    Link(destination: EngramLink.review(minutes: 10).url) {
                        Label(today.minutes > 10 ? "10분 복습" : "지금 복습", systemImage: "timer")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func count(_ today: TodaySnapshot) -> some View {
        Group {
            if today.due > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(today.due)")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6)
                    Text("장").font(.headline)
                }
            } else {
                Text(today.headline)
                    .font(.headline)
                    .lineLimit(2)
            }
        }
    }

    // MARK: 잠금 화면

    private func circular(_ today: TodaySnapshot) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -2) {
                Text("\(today.due)")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .minimumScaleFactor(0.5)
                Text("복습").font(.caption2)
            }
        }
    }

    private func rectangular(_ today: TodaySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(today.headline).font(.headline).widgetAccentable()
            Text(today.detail(now: entry.date)).font(.caption).lineLimit(1)
            if let exam = today.exam {
                Text(exam.label(now: entry.date)).font(.caption).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ today: TodaySnapshot) -> some View {
        var parts: [String] = [today.due > 0 ? "복습 \(today.due)장" : today.headline]
        if let exam = today.exam { parts.append(exam.label(now: entry.date)) }
        return Text(parts.joined(separator: " · "))
    }

    // MARK: 아직 모를 때

    @ViewBuilder
    private var empty: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "rectangle.stack")
            }
        case .accessoryInline:
            Text("Engram을 열어 주세요")
        default:
            VStack(alignment: .leading, spacing: 4) {
                Label("Engram", systemImage: "rectangle.stack").font(.caption.weight(.semibold))
                Text("앱을 한 번 열면 오늘 복습할 카드를 보여 줘요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
