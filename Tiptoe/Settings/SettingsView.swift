import SwiftUI

/// 설정: 기본 브라우저 카드 → 검색엔진 → 브라우징 → 개인정보 보호 → iCloud 동기화 → 정보 (12/14 정리, 하위 화면은 `SettingsPages.swift`).
struct SettingsView: View {
    /// 지금 보고 있는 페이지 (홈페이지 지정용).
    var currentURL: URL?

    @Environment(\.dismiss) private var dismiss

    @AppStorage(SettingsKey.searchEngine) private var searchEngine: SearchEngine = .duckDuckGo
    @AppStorage(SettingsKey.backgroundPlayback) private var backgroundPlayback = true
    @AppStorage(SettingsKey.iCloudSync) private var iCloudSync = false
    // 콘텐츠 차단 "켜짐/꺼짐" 표시가 바로 바뀌게 구독만 한다.
    @AppStorage(SettingsKey.blockAds) private var blockAds = true
    @AppStorage(SettingsKey.blockTrackers) private var blockTrackers = true
    @AppStorage(SettingsKey.hideCookieBanners) private var hideCookieBanners = true
    @AppStorage(SettingsKey.stripTrackingParameters) private var stripTracking = true
    @AppStorage(SettingsKey.httpsOnly) private var httpsOnly = true
    @AppStorage(SettingsKey.safeBrowsing) private var safeBrowsing = true
    /// 직접 입력한 검색엔진 이름을 바꾸면 일반 > 검색엔진 표시도 바로 바뀌게 구독만 한다.
    @AppStorage(SettingsKey.customSearchName) private var customSearchName = ""

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                if DefaultBrowserStatus.shared.isDefault == false && !Self.isStoreScreenshot {
                    Section {
                        defaultBrowserCard
                    }
                }

                Section {
                    NavigationLink {
                        SearchEngineSettingsView()
                    } label: {
                        LabeledContent {
                            Text(SearchEngine.current.name)
                        } label: {
                            Label("검색엔진", systemImage: "magnifyingglass")
                        }
                    }
                }

                Section("브라우징") {
                    NavigationLink {
                        TabSettingsView(currentURL: currentURL)
                    } label: {
                        Label("탭", systemImage: "square.on.square")
                    }
                    NavigationLink {
                        AddressBarSettingsView()
                    } label: {
                        Label("주소창 · 모양", systemImage: "rectangle.bottomthird.inset.filled")
                    }
                    Toggle(isOn: $backgroundPlayback) {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("백그라운드 재생")
                                Text("앱을 내리거나 화면을 꺼도 영상 소리가 계속 나와요. 새로 여는 탭부터 적용돼요.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "speaker.wave.2")
                        }
                    }
                    .tint(Color.tiptoeAccent)
                }

                Section {
                    NavigationLink {
                        ContentBlockingSettingsView()
                    } label: {
                        LabeledContent {
                            Text(blockAds || blockTrackers || hideCookieBanners || stripTracking || httpsOnly || safeBrowsing ? "켜짐" : "꺼짐")
                        } label: {
                            Label { Text("보호") } icon: { ProtectionMark(size: 20) }
                        }
                    }
                    if AppLock.isAvailable || AppLock.shared.mode != .off {
                        Picker(selection: Binding(get: { AppLock.shared.mode },
                                                  set: { new in Task { await AppLock.shared.changeMode(to: new) } })) {
                            ForEach(AppLockMode.allCases) { Text($0.label).tag($0) }
                        } label: {
                            Label("앱 잠금 (\(AppLock.biometryName))", systemImage: "lock.shield")
                        }
                    } else {
                        LabeledContent {
                            Text("기기 암호가 필요해요")
                        } label: {
                            Label("앱 잠금", systemImage: "lock.shield")
                        }
                        .foregroundStyle(.secondary)
                    }
                    NavigationLink {
                        SiteAndDataSettingsView()
                    } label: {
                        Label("사이트별 설정 · 데이터 관리", systemImage: "globe")
                    }
                } header: {
                    Text("개인정보 보호")
                } footer: {
                    Text("Tiptoe는 사용 기록과 통계를 어디에도 보내지 않아요. 충돌 보고는 iOS 설정에서 허용한 경우에만 Apple을 통해 익명으로 전달돼요.")
                }

                Section {
                    Toggle(isOn: $iCloudSync) { Label("iCloud 동기화", systemImage: "icloud") }
                        .tint(Color.tiptoeAccent)
                    if iCloudSync != AppDatabase.isSyncEnabledAtLaunch {
                        Text("앱을 다시 켜면 적용돼요.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } footer: {
                    Text("북마크·바로가기·설정을 내 iCloud로 같은 Apple 계정의 기기끼리 맞춰요. 방문 기록과 열린 탭은 이 기기에만 남아요. Tiptoe나 두잇랩 서버를 거치지 않아요.")
                }

                Section {
                    NavigationLink {
                        AboutSettingsView(version: version)
                    } label: {
                        LabeledContent {
                            Text(version)
                        } label: {
                            Label("정보", systemImage: "info.circle")
                        }
                    }
                }
            }
            .tint(Color.tiptoeAccent)
            .navigationTitle("설정")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    /// 스토어 스크린샷(DEBUG -demoSite)에는 기본 브라우저 안내 카드를 넣지 않는다.
    private static var isStoreScreenshot: Bool {
        #if DEBUG
        return DemoSites.isEnabled
        #else
        return false
        #endif
    }

    private var defaultBrowserCard: some View {
        HStack(spacing: 14) {
            // 앱 아이콘처럼: 크림 바탕 위 공룡 (사파리 나침반 같은 남의 기호는 쓰지 않는다)
            Image("TiptoeSymbol")
                .resizable()
                .scaledToFit()
                .padding(5)
                .frame(width: 52, height: 52)
                .background(Color(red: 0.992, green: 0.969, blue: 0.949), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("기본 브라우저로 설정")
                    .font(.body.weight(.semibold))
                Text("메일·메시지의 링크가 Tiptoe에서 열려요")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button { DefaultBrowserStatus.shared.openSystemSettings() } label: {
                Text("설정")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tiptoeAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 34)
                    .background(Color.tiptoeAccent.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(.vertical, 6)
    }
}
