import SwiftUI

/// 설정 > 보호: 콘텐츠 차단(광고·추적기·쿠키 배너) + 링크·연결 보호(추적 파라미터·HTTPS·안전한 브라우징), 목록 정보, 출처 표기.
struct ContentBlockingSettingsView: View {
    @AppStorage(SettingsKey.blockAds) private var blockAds = true
    @AppStorage(SettingsKey.blockTrackers) private var blockTrackers = true
    @AppStorage(SettingsKey.hideCookieBanners) private var hideCookieBanners = true
    @AppStorage(SettingsKey.autoUpdateRules) private var autoUpdate = true
    @AppStorage(SettingsKey.stripTrackingParameters) private var stripTracking = true
    @AppStorage(SettingsKey.httpsOnly) private var httpsOnly = true
    @AppStorage(SettingsKey.safeBrowsing) private var safeBrowsing = true
    @State private var isChecking = false
    private let blocker = ContentBlocker.shared

    var body: some View {
        List {
            Section {
                Toggle("광고 차단", isOn: $blockAds)
                Toggle("추적기 차단", isOn: $blockTrackers)
                Toggle("쿠키 동의 배너 숨기기", isOn: $hideCookieBanners)
            } header: {
                Text("콘텐츠 차단")
            } footer: {
                Text("바꾼 설정은 다음에 여는 페이지부터 적용돼요. 사이트별로 끄려면 메뉴 > 사이트 보호를 쓰세요.")
            }

            Section("링크 · 연결") {
                Toggle("추적 파라미터 제거", isOn: $stripTracking)
                Toggle("HTTPS 강제", isOn: $httpsOnly)
                Toggle("안전한 브라우징", isOn: $safeBrowsing)
                    .onChange(of: safeBrowsing) { BrowserTab.applySafeBrowsingToOpenTabs() }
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
                Toggle("차단 목록 자동 갱신", isOn: $autoUpdate)
                if autoUpdate {
                    Button {
                        isChecking = true
                        Task {
                            await blocker.checkForUpdates(force: true)
                            isChecking = false
                        }
                    } label: {
                        HStack {
                            Text("지금 확인")
                            if isChecking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isChecking)
                }
            } footer: {
                Text("하루에 한 번까지 두잇랩 홈페이지(doitlab.dev)에서 새 차단 목록 파일을 받아요. 파일만 받고 아무것도 보내지 않아요. 끄면 앱에 들어 있는 목록만 써요(앱 업데이트 때 갱신).")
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
        .tint(Color.tiptoeAccent)
        .navigationTitle("보호")
        .onChange(of: blockAds) { blocker.reapplyAll() }
        .onChange(of: blockTrackers) { blocker.reapplyAll() }
        .onChange(of: hideCookieBanners) { blocker.reapplyAll() }
        .onChange(of: autoUpdate) { _, on in
            if !on { RuleUpdater.removeDownloaded() }
            Task { if on { await blocker.checkForUpdates(force: true) } else { await blocker.applyCurrentSources() } }
        }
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
