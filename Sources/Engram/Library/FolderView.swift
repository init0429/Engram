import AppKit
import SwiftUI

/// 폴더(과목) 화면: 시험 D-day, 폴더 복습, 몰아보기, 문서 모음, 자주 틀리는 카드
struct FolderView: View {
    let folderID: UUID
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: Store
    @ObservedObject private var settings = StudySettings.shared

    var body: some View {
        if let folder = store.folder(folderID) {
            content(folder)
                .navigationTitle(folder.name)
        } else {
            ContentUnavailableView("폴더가 없어요", systemImage: "folder.badge.questionmark")
        }
    }

    private func content(_ folder: Folder) -> some View {
        let docs = store.documents(inFolder: folder.id)
        let ids = Set(docs.map(\.id))
        let cards = store.cards.filter { ids.contains($0.docID) && !$0.isSuspended }
        let due = store.dueCount(docIDs: ids)
        let shaky = cards.filter { $0.srs.lapses > 0 }.sorted { $0.srs.lapses > $1.srs.lapses }.prefix(6)

        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header(folder, docs: docs.count, cards: cards.count)

                HStack(spacing: 10) {
                    Button {
                        app.startReview(folder: folder)
                    } label: {
                        Label(due > 0 ? "복습 \(due)장" : "복습할 카드 없음", systemImage: "rectangle.stack")
                            .frame(minWidth: 140)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(due == 0)

                    Button {
                        app.startCram(folder: folder)
                    } label: {
                        Label("전부 몰아보기 (\(cards.count))", systemImage: "bolt")
                    }
                    .controlSize(.large)
                    .disabled(cards.isEmpty)
                    .help("일정과 상관없이 이 폴더 카드를 전부 풀어 봐요. 복습 일정은 바뀌지 않아요.")
                }

                if let days = folder.daysLeft, days >= 0, !cards.isEmpty {
                    examPlan(days: days, cards: cards, folder: folder)
                }

                stats(cards: cards, ids: ids)

                VStack(alignment: .leading, spacing: 12) {
                    Text("문서").font(.title3.bold())
                    if docs.isEmpty {
                        Text("사이드바에서 문서를 이 폴더로 끌어다 놓거나, 문서를 오른쪽 클릭해서 '폴더로 옮기기'를 고르세요.")
                            .foregroundStyle(.secondary)
                            .padding(20)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                                    .foregroundStyle(.tertiary)
                            )
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                            ForEach(docs) { doc in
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

                if !shaky.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("자주 틀리는 카드").font(.title3.bold())
                        ForEach(Array(shaky)) { card in
                            Button {
                                app.jump(to: card)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: card.symbol)
                                        .foregroundStyle(Color(nsColor: card.tint))
                                        .frame(width: 18)
                                    Text(card.summary).lineLimit(1)
                                    Spacer()
                                    Text("\(card.srs.lapses)번 틀림")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                    Text(store.document(card.docID)?.title ?? "")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .frame(maxWidth: 160, alignment: .trailing)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(_ folder: Folder, docs: Int, cards: Int) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "folder.fill")
                .font(.system(size: 40))
                .foregroundStyle(folder.color)
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.name).font(.largeTitle.bold())
                HStack(spacing: 10) {
                    Text("문서 \(docs)개, 카드 \(cards)장")
                        .foregroundStyle(.secondary)
                    if let s = folder.activeSubject {
                        Label(s.label, systemImage: s.symbol)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(s.color)
                            .help(s.steps.joined(separator: " → "))
                    }
                }
            }
            Spacer()
            if let label = folder.ddayLabel {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(label)
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(folder.color)
                    if let exam = folder.examDate {
                        Text(exam.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Menu {
                Button("폴더 고치기…") { app.editFolder(folder) }
                Divider()
                Button("폴더 지우기…", role: .destructive) { app.deleteFolder(folder) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title2)
            }
            .accessibilityLabel("폴더 메뉴")
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    /// 시험 준비: 안 본 카드를 시험 전까지 나눠 시작하고, 시험날 기억률을 미리 보여 준다.
    /// 복습 간격은 시험까지 남은 기간에 맞춰야 하는데 (Cepeda 외, 2008), 그건 FSRS 가 하고
    /// 여기서는 아직 일정에 들어가지 않은 카드가 남지 않게 한다.
    private func examPlan(days: Int, cards: [Card], folder: Folder) -> some View {
        let unseen = cards.filter { $0.srs.phase == .new }.sorted { $0.createdAt < $1.createdAt }
        let perDay = unseen.isEmpty ? 0 : Int((Double(unseen.count) / Double(max(days, 1))).rounded(.up))
        let exam = folder.examDate ?? Date()
        let known = cards.compactMap { $0.retrievability(now: exam) }
        let predicted = known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
        let shaky = cards.filter { $0.srs.lapses > 0 }.map(\.id)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(folder.color)
                Text(days == 0 ? "오늘이 시험날이에요" : "시험까지 \(days)일").font(.headline)
                Spacer()
            }
            if !unseen.isEmpty && days > 0 {
                HStack(spacing: 12) {
                    Text("아직 한 번도 안 본 카드가 \(unseen.count)장 있어요. 하루 \(perDay)장씩 시작하면 시험 전에 다 볼 수 있어요.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("오늘 \(min(perDay, unseen.count))장 시작") {
                        app.startReview(cardIDs: unseen.prefix(perDay).map(\.id), title: "\(folder.name) 새 카드")
                    }
                    .help("복습 일정에 들어가요. 하루 새 카드 한도와 상관없이 시작해요.")
                }
            }
            if let predicted, days > 0 {
                Text("지금부터 복습을 안 하면 시험날 기억하고 있을 확률은 약 \(Int((predicted * 100).rounded()))%예요. 일정대로 풀면 \(Int((settings.retention * 100).rounded()))% 가까이 유지돼요. 다음 복습이 시험 뒤로 잡힌 카드도 시험 1~3일 전에 한 번씩 다시 보여 줘요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if days <= 2 {
                HStack(spacing: 12) {
                    Text(days == 0 && !shaky.isEmpty
                         ? "자주 틀린 카드부터 한 번 훑어보세요."
                         : "시험 직전에는 전부 몰아보기로 한 번 훑어보세요. 복습 일정은 바뀌지 않아요.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(days == 0 && !shaky.isEmpty ? "틀린 카드 몰아보기" : "전부 몰아보기") {
                        if days == 0 && !shaky.isEmpty {
                            app.startCram(cardIDs: shaky, title: "\(folder.name) 틀린 카드")
                        } else {
                            app.startCram(folder: folder)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(folder.color.opacity(0.1)))
    }

    private func stats(cards: [Card], ids: Set<UUID>) -> some View {
        let now = Date()
        let known = cards.compactMap { $0.retrievability(now: now) }
        let average = known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        let week = store.reviewLog.filter { $0.date >= weekAgo && ids.contains($0.docID) }.count
        let leeches = cards.filter { $0.isLeech }.count
        return HStack(spacing: 12) {
            StatTile(value: average.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", label: "지금 기억하고 있을 확률", symbol: "brain")
            StatTile(value: "\(week)장", label: "최근 7일 복습", symbol: "calendar")
            StatTile(value: "\(cards.filter { $0.srs.phase == .new }.count)장", label: "아직 안 본 카드", symbol: "sparkles")
            StatTile(value: "\(leeches)장", label: "4번 넘게 틀린 카드", symbol: "exclamationmark.triangle")
        }
        .frame(height: 110)
    }
}

// MARK: - 폴더 만들기·고치기

struct FolderEditorSheet: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var study = StudySettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FolderDraft
    @State private var pickingSchoolExam = false

    init(draft: FolderDraft) {
        _draft = State(initialValue: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.folderID == nil ? "새 폴더" : "폴더 고치기").font(.title3.bold())

            TextField("이름", text: $draft.name, prompt: Text("예: 물리학, 1학기 중간고사"))
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("색").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(Folder.palette.indices, id: \.self) { i in
                        Button {
                            draft.colorIndex = i
                        } label: {
                            Circle()
                                .fill(Folder.palette[i])
                                .frame(width: 20, height: 20)
                                .padding(3)
                                .overlay(Circle().strokeBorder(draft.colorIndex == i ? Color.primary : Color.clear, lineWidth: 2))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if study.subjectStages {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("과목", selection: $draft.subject) {
                        Text("정하지 않음 (기본 복습)").tag(StudySubject?.none)
                        Divider()
                        ForEach(StudySubject.allCases) { s in
                            Label(s.label, systemImage: s.symbol).tag(StudySubject?.some(s))
                        }
                    }
                    Text(draft.subject.map { "\($0.label) 복습: " + $0.steps.joined(separator: " → ") }
                         ?? "과목을 정하면 이 폴더 문서들이 그 과목에 맞는 복습 단계로 풀려요. 문서마다 따로 바꿀 수도 있어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("시험 날짜 정하기", isOn: $draft.hasExam)
                if draft.hasExam {
                    HStack {
                        DatePicker("시험 날짜", selection: $draft.examDate, displayedComponents: .date)
                            .datePickerStyle(.field)
                        Button("학교 일정에서…") { pickingSchoolExam = true }
                            .buttonStyle(.link)
                            .help("나이스 학사일정에서 우리 학교 시험 날짜를 골라요")
                    }
                    Text("홈과 폴더 화면에 D-day가 보이고, 하루에 몇 장씩 보면 되는지 알려 줘요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.folderID == nil ? "만들기" : "저장") {
                    app.saveFolder(draft)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
        .sheet(isPresented: $pickingSchoolExam) {
            SchoolExamSheet(mode: .pick { date in
                draft.examDate = date
                draft.hasExam = true
            })
        }
    }
}
