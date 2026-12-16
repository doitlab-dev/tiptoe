import SwiftUI

/// ≡ 메뉴의 "설정" 칸에서 바로 여는 설정 화면들 (12/14 메뉴 개편 A안: 설정 한 칸을 거치지 않고 카테고리로 바로).
enum SettingsPage: String, Identifiable {
    case search, tabs, addressBar, protection, appLock, siteData, iCloud, about
    var id: String { rawValue }
}

/// 설정 화면 하나를 시트로 띄운다. 그 안에서 더 들어가는 화면은 그대로 밀어 넣는다.
struct SettingsPageSheet: View {
    let page: SettingsPage
    var currentURL: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("완료") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
        }
        .tint(Color.tiptoeAccent)
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .search: SearchEngineSettingsView()
        case .tabs: TabSettingsView(currentURL: currentURL)
        case .addressBar: AddressBarSettingsView()
        case .protection: ContentBlockingSettingsView()
        case .appLock: AppLockSettingsView()
        case .siteData: SiteAndDataSettingsView()
        case .iCloud: ICloudSyncSettingsView()
        case .about: AboutSettingsView(version: SettingsPage.versionText)
        }
    }
}

extension SettingsPage {
    /// "1.0.5 (54)"
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }
}

/// 설정 > 앱 잠금.
struct AppLockSettingsView: View {
    var body: some View {
        List {
            Section {
                if AppLock.isAvailable || AppLock.shared.mode != .off {
                    Picker(selection: Binding(get: { AppLock.shared.mode },
                                              set: { new in Task { await AppLock.shared.changeMode(to: new) } })) {
                        ForEach(AppLockMode.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Text("잠글 곳")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } else {
                    Text("기기 암호를 설정하면 쓸 수 있어요.")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("앱을 열 때 \(AppLock.biometryName)(또는 기기 암호)로 확인해요.")
            }
        }
        .tint(Color.tiptoeAccent)
        .navigationTitle("앱 잠금")
    }
}

/// 설정 > iCloud 동기화.
struct ICloudSyncSettingsView: View {
    @AppStorage(SettingsKey.iCloudSync) private var iCloudSync = false

    var body: some View {
        List {
            Section {
                Toggle("iCloud 동기화", isOn: $iCloudSync)
                    .tint(Color.tiptoeAccent)
                if iCloudSync != AppDatabase.isSyncEnabledAtLaunch {
                    Text("앱을 다시 켜면 적용돼요.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("북마크·바로가기·설정을 내 iCloud로 같은 Apple 계정의 기기끼리 맞춰요. 방문 기록과 열린 탭은 이 기기에만 남아요. Tiptoe나 두잇랩 서버를 거치지 않아요.")
            }
        }
        .navigationTitle("iCloud 동기화")
    }
}
