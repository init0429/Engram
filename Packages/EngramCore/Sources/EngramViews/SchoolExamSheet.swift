import EngramCore
import EngramLibrary
import SwiftUI

/// 나이스 학사일정에서 우리 학교 시험 기간을 찾아 폴더 D-day 로 넣는다.
/// 보내는 것은 학교 이름·코드와 날짜뿐이고, 고른 학교는 이 맥에만 기억한다.
public struct SchoolExamSheet: View {
    public enum Mode {
        /// 시험 기간을 고르면 폴더들에 넣는다 (설정에서)
        case assign
        /// 시험 기간 하나를 골라 돌려준다 (폴더 고치기에서)
        case pick((Date) -> Void)
    }

    let mode: Mode

    public init(mode: Mode) { self.mode = mode }
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var study = StudySettings.shared
    @ObservedObject private var store = Store.shared

    private enum Step: Equatable { case search, loading, needsKey, periods, failed(String) }

    @State private var step: Step = .search
    @State private var query = ""
    @State private var schools: [School] = []
    @State private var searching = false
    @State private var school: School?
    @State private var events: [SchoolEvent] = []
    @State private var grade: Int = 1
    @State private var chosen: ExamPeriod?
    @State private var folderIDs: Set<UUID> = []
    @State private var keyDraft = ""

    private var periods: [ExamPeriod] {
        let today = NEIS.day(Date())
        return NEIS.examPeriods(events, grade: grade).filter { $0.lastDay >= today }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("학교 시험 일정 가져오기").font(.title3.bold())
                Spacer()
                if let school, step != .search {
                    Button("다른 학교") { step = .search; self.school = nil; events = [] }
                        .linkButtonStyle()
                        .help(school.name)
                }
            }
            Group {
                switch step {
                case .search: searchStep
                case .loading:
                    ProgressView("학사일정을 받는 중…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .needsKey: keyStep
                case .periods: periodsStep
                case .failed(let message): failedStep(message)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                Text("나이스 교육정보 개방 포털의 공개 학사일정이에요. 학교 이름과 날짜만 보내요.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("닫기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if case .assign = mode, step == .periods {
                    Button("D-day 넣기", action: assign)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(chosen == nil || folderIDs.isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 540, height: 500)
        .onAppear {
            grade = study.profile?.grade ?? 1
            keyDraft = study.neisKey
            if let saved = study.school {
                query = saved.name
                load(saved)
            }
        }
    }

    // MARK: 학교 찾기

    private var searchStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("학교 이름", text: $query, prompt: Text("예: 한빛고등학교"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(search)
                Button("찾기", action: search)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
            }
            if searching {
                ProgressView().controlSize(.small)
            } else if schools.isEmpty {
                Text("학교 이름을 넣고 찾아요. 중학교와 고등학교만 나와요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            List(schools) { s in
                Button {
                    load(s)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                            Text("\(s.region) · \(s.kind)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .borderedListStyle()
            .opacity(schools.isEmpty ? 0 : 1)
        }
    }

    private func search() {
        let q = query
        searching = true
        Task {
            do {
                let found = try await NEISClient().searchSchools(q)
                await MainActor.run {
                    schools = found
                    searching = false
                    if found.isEmpty { step = .failed("'\(q)'(으)로 찾은 중·고등학교가 없어요. 학교 이름을 정확히 넣어 보세요.") }
                }
            } catch {
                await MainActor.run {
                    searching = false
                    step = .failed(message(error))
                }
            }
        }
    }

    // MARK: 일정 받기

    private func load(_ s: School) {
        school = s
        step = .loading
        let year = NEIS.schoolYear(containing: Date())
        Task {
            do {
                let found = try await NEISClient().events(for: s, from: year.from, to: year.to)
                await MainActor.run {
                    events = found
                    study.school = s
                    chosen = nil
                    step = .periods
                }
            } catch NEISClient.Failure.needsKey {
                await MainActor.run { step = .needsKey }
            } catch {
                await MainActor.run { step = .failed(message(error)) }
            }
        }
    }

    private var keyStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("한 해 학사일정을 다 받으려면 인증키가 필요해요", systemImage: "key")
                .font(.headline)
            Text("나이스는 인증키 없이 부르면 5건까지만 보여 줘요. 교육정보 개방 포털에 가입하고 인증키를 신청하면 바로 받을 수 있어요(무료). 받은 키를 아래에 붙여 넣어요.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link("open.neis.go.kr에서 인증키 신청하기", destination: URL(string: "https://open.neis.go.kr")!)
            HStack {
                SecureField("인증키", text: $keyDraft)
                    .textFieldStyle(.roundedBorder)
                Button("저장하고 다시 받기") {
                    study.neisKey = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let school { load(school) }
                }
                .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("키는 이 맥에만 저장돼요. 설정 › 나에서 지울 수 있어요. 시험 날짜는 폴더 고치기에서 직접 넣어도 돼요.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: 시험 기간 고르기

    private var periodsStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(school?.name ?? "").font(.headline)
                Spacer()
                Picker("학년", selection: $grade) {
                    ForEach(1...3, id: \.self) { Text("\($0)학년").tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                .onChange(of: grade) { _, _ in chosen = nil }
            }
            if periods.isEmpty {
                Text("남은 시험이 학사일정에 아직 없어요. 학교가 일정을 올리면 다시 가져오거나, 폴더 고치기에서 직접 넣어요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(periods) { p in
                    Button {
                        choose(p)
                    } label: {
                        HStack {
                            Image(systemName: chosen == p ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(chosen == p ? Color.accentColor : Color.secondary)
                            Text(p.name)
                            Spacer()
                            Text(p.rangeLabel).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(chosen == p ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.04)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if case .assign = mode, chosen != nil {
                folderPicker
            }
        }
    }

    private var folderPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("어느 폴더에 넣을까요?").font(.subheadline.weight(.semibold)).padding(.top, 6)
            if store.folders.isEmpty {
                Text("폴더가 없어요. 사이드바에서 폴더를 먼저 만들어요.").font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(store.folders) { f in
                        Toggle(isOn: Binding(get: { folderIDs.contains(f.id) },
                                             set: { if $0 { folderIDs.insert(f.id) } else { folderIDs.remove(f.id) } })) {
                            HStack {
                                Text(f.name)
                                if let d = f.daysLeft, d >= 0 {
                                    Text("지금 D-\(d)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .checkboxStyle()
                    }
                }
            }
        }
    }

    private func choose(_ p: ExamPeriod) {
        if case .pick(let onPick) = mode {
            if let date = NEIS.date(p.firstDay) { onPick(date) }
            dismiss()
            return
        }
        chosen = p
        if folderIDs.isEmpty {
            // 시험 날짜가 없거나 지난 폴더를 골라 둔다
            folderIDs = Set(store.folders.filter { ($0.daysLeft ?? -1) < 0 }.map(\.id))
        }
    }

    private func assign() {
        guard let p = chosen, let date = NEIS.date(p.firstDay) else { return }
        for id in folderIDs {
            store.updateFolder(id) { $0.examDate = date }
        }
        dismiss()
    }

    // MARK: 오류

    private func failedStep(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            Button("다시 찾기") { step = .search }
        }
    }

    private func message(_ error: Error) -> String {
        switch error {
        case NEISClient.Failure.network(let m): return "나이스에 연결하지 못했어요. 인터넷 연결을 확인해 주세요. (\(m))"
        case NEISClient.Failure.service(let m): return "나이스가 요청을 받지 않았어요: \(m)"
        case NEISClient.Failure.needsKey: return "인증키가 필요해요."
        default: return error.localizedDescription
        }
    }
}
