import SwiftUI

/// 페이지가 다른 앱을 열려고 할 때 바 위에 뜨는 확인 카드. 화면을 막지 않는다.
struct AppOpenCard: View {
    let tab: BrowserTab
    @State private var remember = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.title2)
                    .foregroundStyle(Color.tiptoeAccent)
                    .frame(width: 44, height: 44)
                    .background(Color.tiptoeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("다른 앱으로 이동할까요?")
                        .font(.body.weight(.semibold))
                    // 실제로 요청한 곳(광고 프레임 등)과 열려는 곳(앱 스킴·주소)을 보여 준다(12/10 보안 리포트 H4).
                    // "다시 묻지 않기"는 이 출처 + 이 앱 스킴에만 저장된다.
                    Text("\(tab.pendingAppOrigin ?? tab.url?.host() ?? "이 페이지")에서 다른 앱을 열려고 해요")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let target = tab.pendingAppURL {
                        Text(Self.describe(target))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    tab.pendingAppURL = nil
                } label: {
                    Text("여기서 계속 보기")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .foregroundStyle(.primary)

                Button {
                    tab.openPendingApp(rememberForSite: remember)
                } label: {
                    Text("앱 열기")
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color.tiptoeAccent, in: Capsule())
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Toggle(isOn: $remember) {
                Text("이 사이트에서 이 앱은 다시 묻지 않기")
                    .font(.footnote)
            }
            .toggleStyle(CheckboxToggleStyle())
        }
        .padding(18)
        .tiptoeGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
        // 다른 요청으로 카드가 다시 뜨면 체크를 풀어 둔다.
        .onChange(of: tab.pendingAppURL) { remember = false }
    }

    /// 열려는 곳: 스킴과 그 뒤 앞부분(결제·전화·문자처럼 무엇을 하려는지 보이게). 너무 길면 자른다.
    static func describe(_ url: URL) -> String {
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        return text.count > 90 ? String(text.prefix(90)) + "…" : text
    }
}

/// 작은 체크박스 모양 토글.
struct CheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? Color.tiptoeAccent : .secondary)
                configuration.label
                    .foregroundStyle(.primary)
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
