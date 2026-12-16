import SwiftUI

/// 홈의 공부 통계: 실제로 얼마나 기억하는지, 확신한 만큼 맞히는지, 읽고 나서 한 예상이 맞았는지.
/// 아는 느낌은 실제보다 크기 쉽다 (Koriat & Bjork 2005). 숫자로 보면 덜 속는다.
struct StudyInsights: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var settings = StudySettings.shared
    @State private var period: Period = .month
    @State private var report: Report?

    enum Period: String, CaseIterable, Identifiable {
        case month = "최근 30일"
        case quarter = "최근 90일"
        case all = "전체"

        var id: String { rawValue }

        func since(_ now: Date) -> Date? {
            switch self {
            case .month: return now.addingTimeInterval(-30 * 86_400)
            case .quarter: return now.addingTimeInterval(-90 * 86_400)
            case .all: return nil
            }
        }
    }

    struct Report: Sendable {
        var retention: StudyStats.Retention
        var calibration: StudyStats.Calibration
        var outcomes: [StudyStats.PredictionOutcome]
    }

    /// 다시 셀 때: 기록이 늘거나, 기간·목표·매개변수가 바뀌면
    private var key: String {
        "\(store.reviewLog.count)-\(store.predictions.count)-\(period.rawValue)-\(settings.retention)-\(Scheduler.parameters.hashValue)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("공부 통계").font(.title3.bold())
                Text("내가 얼마나 기억하는지, 내 느낌이 맞는지")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("기간", selection: $period) {
                    ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if let report {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)],
                          alignment: .leading, spacing: 12) {
                    retentionTile(report.retention)
                    calibrationTile(report.calibration)
                    predictionTile(report.outcomes)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: key) { await recompute() }
    }

    private func recompute() async {
        let cards = store.realCards
        let log = store.reviewLog
        let predictions = store.predictions
        let parameters = Scheduler.parameters
        let now = Date()
        let since = period.since(now)
        let result = await Task.detached(priority: .utility) { () -> Report in
            Report(retention: StudyStats.retention(cards: cards, log: log, parameters: parameters, since: since),
                   calibration: StudyStats.calibration(log: log, since: since),
                   outcomes: StudyStats.outcomes(predictions, log: log, now: now))
        }.value
        if !Task.isCancelled { report = result }
    }

    // MARK: 실제 기억률

    private func retentionTile(_ r: StudyStats.Retention) -> some View {
        let target = settings.retention
        return InsightTile(title: "실제 기억률", symbol: "brain.head.profile") {
            if let actual = r.actual {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(percent(actual)).font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("목표 \(percent(target))").foregroundStyle(.secondary)
                }
                if let range = r.interval {
                    Text("다시 본 복습 \(r.reviews)번 · 실제로는 \(percent(range.lowerBound))~\(percent(range.upperBound)) 사이일 거예요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(retentionNote(r, target: target))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("하루 넘게 지나서 다시 본 카드가 아직 없어요. 복습이 쌓이면 실제로 몇 %를 떠올리는지 목표와 견줘 보여 드려요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help("하루 넘게 지나서 다시 본 복습에서 '다시'가 아닌 비율이에요. FSRS 가 그때 예상한 비율과도 견줘요.")
    }

    private func retentionNote(_ r: StudyStats.Retention, target: Double) -> String {
        guard let versusTarget = StudyStats.compare(r, to: target) else {
            return "\(StudyStats.minimumReviews)번이 넘으면 목표와 견줘 드려요. 지금은 숫자가 크게 흔들려요."
        }
        let predicted = r.predicted ?? target
        switch versusTarget {
        case .close:
            return "목표만큼 기억하고 있어요."
        case .higher:
            return "목표보다 잘 기억해요. 설정에서 목표 기억률을 조금 낮추면 복습이 줄어요."
        case .lower:
            if predicted < target - StudyStats.tolerance {
                return "늦게 복습한 카드가 많아서 그때 예상도 \(percent(predicted))였어요. 제때 복습하면 목표에 가까워져요."
            }
            if StudyStats.compare(r, to: predicted) == .lower {
                return "FSRS 가 예상한 \(percent(predicted))보다 잘 잊고 있어요. 기록이 쌓이면 내 기록으로 맞추기가 간격을 줄여요."
            }
            return "목표보다 조금 덜 기억해요."
        }
    }

    // MARK: 확신도

    private func calibrationTile(_ c: StudyStats.Calibration) -> some View {
        InsightTile(title: "확신한 만큼 맞혔나", symbol: "checkmark.seal") {
            if c.total == 0 {
                Text(settings.askConfidence
                     ? "복습할 때 확신도를 고르면, 확신도마다 실제로 맞힌 비율을 보여 드려요."
                     : "확신도를 고르면 '확실하다'고 한 카드를 정말 맞히는지 보여 드려요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !settings.askConfidence {
                    Button("확신도 고르기 켜기") { settings.askConfidence = true }
                        .controlSize(.small)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(c.rows, id: \.confidence) { row in
                        ConfidenceBar(row: row)
                    }
                }
                if let note = calibrationNote(c) {
                    Text(note)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .help("정답을 보기 전에 고른 확신도별로 실제로 맞힌 비율이에요. 확실하다고 한 것은 거의 다 맞히고, 모르겠다고 한 것은 자주 틀리면 내 느낌이 정확한 거예요.")
    }

    private func calibrationNote(_ c: StudyStats.Calibration) -> String? {
        let sure = c.row(.sure)
        if sure.count >= 10, let rate = sure.rate, rate < 0.85 {
            return "확실하다고 한 카드의 \(percent(1 - rate))를 틀렸어요. 확실한 느낌이 들어도 답을 써서 확인해 보세요."
        }
        guard c.total >= 20, let gamma = c.gamma else {
            return c.total < 20 ? "기록이 \(c.total)번이에요. 20번이 넘으면 확신도가 맞고 틀림을 잘 가리는지 말씀드릴게요." : nil
        }
        if gamma >= 0.5 { return "확신도가 맞고 틀림을 잘 가려요. 모르겠다고 한 카드부터 다시 보면 돼요." }
        if gamma < 0.2 { return "확신도와 결과가 따로 놀아요. 답을 끝까지 떠올려 본 다음 확신도를 골라 보세요." }
        return "확신도가 맞고 틀림을 어느 정도 가려요."
    }

    // MARK: 다음 복습 예상

    private func predictionTile(_ outcomes: [StudyStats.PredictionOutcome]) -> some View {
        InsightTile(title: "읽고 나서 한 예상", symbol: "eye") {
            if outcomes.isEmpty {
                Text(settings.askPrediction
                     ? "문서를 읽으며 카드를 \(StudyStats.minimumPredictionCards)장 넘게 만들고 나오면, 다음 복습에서 몇 %를 떠올릴지 물어요. 나중에 실제 결과와 견줘 드려요."
                     : "설정의 떠올리기에서 켜면, 읽기를 마칠 때 다음 복습에서 몇 %를 떠올릴지 적고 실제 결과와 견줘요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(outcomes.suffix(3).reversed()) { o in
                        PredictionRow(outcome: o, title: store.document(o.prediction.docID)?.title ?? "지운 문서")
                    }
                }
                Text(predictionNote(outcomes))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help("읽은 직후에는 아는 느낌이 실제보다 크기 쉬워요. 예상과 결과를 견줘 보면 언제 더 복습해야 하는지 감이 생겨요.")
    }

    private func predictionNote(_ outcomes: [StudyStats.PredictionOutcome]) -> String {
        guard let bias = StudyStats.predictionBias(outcomes) else {
            return "결과는 카드를 다음 날 이후 다시 보면 채워져요."
        }
        let points = Int((abs(bias) * 100).rounded())
        if points <= 5 { return "예상이 실제와 거의 맞아요." }
        if bias > 0 { return "평균 \(points)%p 높게 예상했어요. 읽은 직후의 아는 느낌보다 한 번 더 떠올려 보는 게 정확해요." }
        return "평균 \(points)%p 낮게 예상했어요. 생각보다 잘 기억하고 있어요."
    }
}

func percent(_ x: Double) -> String { "\(Int((x * 100).rounded()))%" }

/// 통계 칸 하나
private struct InsightTile<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.headline)
            content
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.05)))
    }
}

/// 확신도 한 줄: 이름, 맞힌 비율 막대, 횟수
private struct ConfidenceBar: View {
    let row: StudyStats.ConfidenceRow

    var body: some View {
        HStack(spacing: 8) {
            Text(row.confidence.label)
                .font(.callout)
                .frame(width: 78, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if let rate = row.rate {
                        Capsule().fill(color.opacity(0.75))
                            .frame(width: max(4, geo.size.width * rate))
                    }
                }
            }
            .frame(height: 8)
            Text(row.rate.map(percent) ?? "–")
                .font(.callout.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
            Text("\(row.count)번")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.confidence.label): \(row.count)번 중 \(row.rate.map(percent) ?? "기록 없음") 맞힘")
    }

    private var color: Color {
        switch row.confidence {
        case .sure: return .green
        case .maybe: return .orange
        case .unsure: return .gray
        }
    }
}

/// 예상 한 줄: 문서, 예상 → 실제
private struct PredictionRow: View {
    let outcome: StudyStats.PredictionOutcome
    let title: String

    var body: some View {
        let p = outcome.prediction
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout).lineLimit(1)
                Text(p.date.formatted(.dateTime.month().day()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("예상 \(percent(p.predicted))").font(.callout.monospacedDigit())
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
            if let actual = outcome.actual {
                Text("실제 \(percent(actual))")
                    .font(.callout.monospacedDigit().bold())
                    .foregroundStyle(outcome.settled ? Color.primary : Color.secondary)
            } else {
                Text("기다리는 중").font(.callout).foregroundStyle(.secondary)
            }
        }
        .help(outcome.checked > 0
              ? "\(Set(p.cardIDs).count)장 중 \(outcome.checked)장을 다시 봤고 \(outcome.recalled)장을 떠올렸어요"
              : "다음 날 이후 이 카드들을 다시 보면 결과가 채워져요")
    }
}

/// 읽기를 마칠 때: 이번에 만든 카드를 다음 복습에서 얼마나 떠올릴지 적어 둔다.
/// 눌러 놓은 값이 없게 버튼으로 고른다 (처음 보이는 값에 끌리지 않게).
struct PredictionSheet: View {
    let ask: PredictionAsk
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    private let choices: [Double] = [0.2, 0.4, 0.6, 0.8, 1.0]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("다음 복습 때 얼마나 떠올릴까요?")
                .font(.title2.bold())
            Text("'\(ask.title)'에서 카드 \(ask.cardIDs.count)장을 만들었어요. 며칠 뒤 다음 복습에서 몇 장이나 떠올릴 것 같아요?")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(choices, id: \.self) { p in
                    Button {
                        store.addPrediction(RecallPrediction(docID: ask.docID, date: Date(),
                                                             cardIDs: ask.cardIDs, predicted: p))
                        dismiss()
                    } label: {
                        VStack(spacing: 2) {
                            Text(percent(p)).font(.title3.bold().monospacedDigit())
                            Text("약 \(Int((Double(ask.cardIDs.count) * p).rounded()))장")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                }
            }
            Text("나중에 실제 결과와 견줘서 홈의 공부 통계에 보여 드려요. 읽은 직후의 아는 느낌이 얼마나 맞는지 알 수 있어요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("다시 묻지 않기") {
                    StudySettings.shared.askPrediction = false
                    dismiss()
                }
                .buttonStyle(.link)
                .help("설정의 떠올리기에서 다시 켤 수 있어요")
                Spacer()
                Button("건너뛰기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
