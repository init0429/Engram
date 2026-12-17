import EngramCore
import SwiftUI

/// 사용자 테스트용 통계를 내보내기 전에 보여 주는 화면 (맥·iPad·iPhone 같이 쓴다).
/// 파일에 들어갈 내용을 글자 그대로 모두 보여 주고, 저장·보내기는 앱마다 아래 단추로 한다.
public struct UsageReportView<Actions: View>: View {
    let report: UsageReport
    let actions: Actions

    public init(report: UsageReport, @ViewBuilder actions: () -> Actions) {
        self.report = report
        self.actions = actions()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("사용 통계 내보내기").font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Label("들어가는 것: 카드·문서·복습 수, 날마다 복습한 수, 실제 기억률, 켜 둔 기능, 처음 고른 프로필(학년·목표)",
                      systemImage: "checkmark.circle")
                Label("들어가지 않는 것: 카드와 문서 내용, 제목, 폴더 이름, 학교, 메모, 날짜와 시각(만든 날만)",
                      systemImage: "xmark.circle")
                Label("앱은 이 파일을 어디에도 보내지 않아요. 저장한 다음 직접 건네 주세요.", systemImage: "hand.raised")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            Text("파일에 들어가는 내용 그대로예요")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                Text(report.text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            .accessibilityLabel("내보낼 통계 내용")
            HStack {
                Spacer()
                actions
            }
        }
        .padding(20)
    }
}
