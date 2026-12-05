import SwiftUI

/// HTTPS로 열지 못했을 때 바 위에 뜨는 카드: HTTP로 계속할지 묻는다.
struct HTTPSFallbackCard: View {
    let tab: BrowserTab

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "lock.slash")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .frame(width: 44, height: 44)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("보안 연결을 쓸 수 없어요")
                        .font(.body.weight(.semibold))
                    Text("\(tab.httpsFailedURL?.host() ?? "이 사이트")는 HTTPS를 지원하지 않아요. HTTP로 열면 주고받는 내용이 암호화되지 않아요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button {
                    tab.dismissHTTPSFailure()
                } label: {
                    Text("돌아가기")
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color.tiptoeAccent, in: Capsule())
                }
                .foregroundStyle(.white)

                Button {
                    tab.continueWithHTTP()
                } label: {
                    Text("HTTP로 계속")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .tiptoeGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
    }
}
