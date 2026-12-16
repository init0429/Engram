import AppKit
import SwiftUI

/// 설정 › AI. 기본은 기기 안 AI이고, 원하는 사람만 자기 Claude API 키를 넣는다.
struct AssistantSettingsTab: View {
    @ObservedObject var study: StudySettings
    @State private var keyDraft = ""
    @State private var savedKey: String?
    @State private var keyMessage: String?
    private let onDevice = OnDeviceStatus.current

    var body: some View {
        Form {
            Section {
                Picker("도우미", selection: $study.aiChoice) {
                    ForEach(AssistantChoice.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if study.aiChoice == .auto {
                    Label(onDevice.isAvailable ? onDevice.message : onDevice.message + " 지금은 규칙으로 찾아요.",
                          systemImage: onDevice.isAvailable ? "checkmark.circle" : "info.circle")
                        .font(.callout)
                        .foregroundStyle(onDevice.isAvailable ? Color.green : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("AI 도우미")
            } footer: {
                Text("AI가 하는 일은 두 가지예요. 문서에서 카드·응용 질문 후보를 찾고(늘 원문 쪽을 근거로 달아요, 카드는 고른 것만 만들어요), 복습 때 내가 쓴 답에서 빠진 점을 짚어 줘요(정답을 본 뒤에만). 답을 대신 써 주는 대화 기능은 일부러 두지 않았어요. 직접 떠올리고 만들어야 오래 남아요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if study.aiChoice == .claude {
                ageSection
                keySection
                modelSection
                consentSection
            }
        }
        .formStyle(.grouped)
        .onAppear { savedKey = APIKeyStore.load() }
    }

    // MARK: 나이

    private var ageSection: some View {
        Section {
            if study.isSchoolStudent {
                Label("프로필이 중·고등학생이에요. 만 18세 미만이면 Claude 대신 기기 안 AI를 써 주세요.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("만 18세 이상이에요", isOn: $study.claudeAdult)
        } header: {
            Text("Claude 쓰기 전에")
        } footer: {
            Text("Anthropic의 API 약관은 만 18세 이상만 쓸 수 있게 하고 있어요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 키

    private var keySection: some View {
        Section {
            if let savedKey {
                LabeledContent("저장한 키", value: APIKeyStore.masked(savedKey))
                Button("키 지우기", role: .destructive) {
                    APIKeyStore.delete()
                    self.savedKey = nil
                    keyMessage = nil
                }
            } else {
                SecureField("API 키", text: $keyDraft, prompt: Text("sk-ant-…"))
                HStack {
                    Button("저장") {
                        if APIKeyStore.save(keyDraft) {
                            savedKey = APIKeyStore.load()
                            keyDraft = ""
                            keyMessage = nil
                        } else {
                            keyMessage = "키체인에 저장하지 못했어요."
                        }
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer()
                    Link("키 만들기", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                }
            }
            if let keyMessage {
                Text(keyMessage).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("API 키")
        } footer: {
            Text("키는 이 맥의 키체인에만 저장해요. 동기화·내보내기·백업에는 들어가지 않아요. 쓴 만큼 내 Anthropic 계정에 요금이 붙어요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 모델과 비용

    private var modelSection: some View {
        Section {
            Picker("모델", selection: $study.claudeModel) {
                ForEach(AssistantModel.allCases) { model in
                    Text("\(model.label) · \(model.note)").tag(model)
                }
            }
            LabeledContent("30쪽 단원에서 후보 찾기") {
                Text("약 " + AssistantCost.label(Self.sampleEstimate(study.claudeModel)))
                    .monospacedDigit()
            }
            LabeledContent("답 비교 한 번") {
                Text("약 " + AssistantCost.label(AssistantCost.dollars(model: study.claudeModel, input: 900, output: 600)))
                    .monospacedDigit()
            }
        } header: {
            Text("모델")
        } footer: {
            Text("값은 100만 토큰당 Opus 5.5 $4/$20, Sonnet 5.5 $2/$10, Haiku 5.5 $0.10/$0.50(입력/출력)으로 어림한 거예요. 한글 한 글자를 1토큰쯤으로 쳤고, 모델이 생각하는 데 쓰는 토큰에 따라 달라져요. 찾기를 마치면 실제로 쓴 토큰으로 다시 알려 드려요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 한 쪽에 1,500자쯤 되는 30쪽 단원
    static func sampleEstimate(_ model: AssistantModel) -> Double {
        let page = String(repeating: "가", count: 1_500)
        let pages = (0..<30).map { TermSuggester.PageText(page: $0, text: page) }
        return AssistantCost.estimate(pages, model: model).dollars
    }

    // MARK: 동의

    private var consentSection: some View {
        Section {
            Toggle("이 내용을 Claude로 보내는 데 동의해요", isOn: $study.claudeConsent)
                .disabled(!study.claudeAdult)
        } header: {
            Text("밖으로 나가는 것")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("• 후보 찾기: 고른 문서의 쪽 글자(필기 쪽은 빼요)와 그 문서에서 이미 만든 카드의 답")
                Text("• 답 비교: 카드의 질문·정답과 내가 쓴 답")
                Text("• 보내지 않는 것: PDF 파일 자체, 그림, 복습 기록, 프로필, 다른 문서")
                Text("보낸 내용은 Anthropic 서버에서 처리되고, Anthropic의 API 약관과 개인정보 처리방침을 따라요. 동의를 끄면 다시 기기 안 AI(없으면 규칙)로 찾아요.")
                    .padding(.top, 2)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension StudySettings {
    /// Claude 를 골랐는데 아직 쓸 준비가 안 됐으면 그 까닭 (화면에 보여 준다)
    var claudeBlocker: String? {
        guard aiChoice == .claude else { return nil }
        if !claudeAdult { return "Claude를 쓰려면 설정 › AI에서 나이를 확인해 주세요." }
        if APIKeyStore.load() == nil { return "Claude를 쓰려면 설정 › AI에서 API 키를 넣어 주세요." }
        if !claudeConsent { return "Claude를 쓰려면 설정 › AI에서 보내는 내용에 동의해 주세요." }
        return nil
    }
}
