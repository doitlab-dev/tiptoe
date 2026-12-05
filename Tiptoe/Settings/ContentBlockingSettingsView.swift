import SwiftUI

/// 설정 > 콘텐츠 차단: 종류별 켜기/끄기, 목록 정보, 출처 표기.
struct ContentBlockingSettingsView: View {
    @AppStorage(SettingsKey.blockAds) private var blockAds = true
    @AppStorage(SettingsKey.blockTrackers) private var blockTrackers = true
    @AppStorage(SettingsKey.hideCookieBanners) private var hideCookieBanners = true
    private let blocker = ContentBlocker.shared

    var body: some View {
        List {
            Section {
                Toggle("광고 차단", isOn: $blockAds)
                Toggle("추적기 차단", isOn: $blockTrackers)
                Toggle("쿠키 동의 배너 숨기기", isOn: $hideCookieBanners)
            } footer: {
                Text("바꾼 설정은 다음에 여는 페이지부터 적용돼요. 사이트별로 끄려면 메뉴 > 사이트 보호를 쓰세요.")
            }

            Section("차단 목록") {
                if let failure = blocker.failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if !blocker.isReady {
                    HStack { ProgressView(); Text("준비 중").foregroundStyle(.secondary) }
                }
                listRow("EasyList + 한국 목록 (광고)", key: "ads")
                listRow("EasyPrivacy (추적기)", key: "privacy")
                listRow("EasyList Cookie List", key: "cookies")
            }

            Section {
                Text("EasyList, EasyPrivacy, KoreanList: The EasyList authors (https://easylist.to/), CC BY-SA 3.0. Tiptoe용 형식으로 변환했어요.")
                Text("EasyList Cookie List: The EasyList authors (https://easylist.to/), CC BY 3.0.")
                Text("YousList: yous (https://github.com/yous/YousList), CC BY 4.0. Tiptoe용 형식으로 변환했어요.")
            } header: {
                Text("출처")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .navigationTitle("콘텐츠 차단")
        .onChange(of: blockAds) { blocker.reapplyAll() }
        .onChange(of: blockTrackers) { blocker.reapplyAll() }
        .onChange(of: hideCookieBanners) { blocker.reapplyAll() }
    }

    private func listRow(_ title: String, key: String) -> some View {
        LabeledContent(title) {
            if let info = blocker.info[key] {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("규칙 \(info.rules.formatted())개")
                    if !info.version.isEmpty {
                        Text(info.version.prefix(8).description).font(.caption)
                    }
                }
            } else {
                Text("-")
            }
        }
    }
}
