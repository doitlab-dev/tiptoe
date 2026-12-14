import SwiftUI

// 설정 첫 화면을 짧게 두려고 묶은 하위 화면들 (12/14 메뉴 정리).
// 첫 화면: 기본 브라우저 카드 → 검색엔진 → 브라우징(탭 · 주소창 · 모양 · 백그라운드 재생)
//        → 개인정보 보호(보호 · 앱 잠금 · 사이트별 설정 · 데이터 관리) → iCloud 동기화 → 정보.

/// 설정 > 탭: 탭 보기·정리·시크릿 탭 닫기 + 새 탭(열면 무엇을, 새 탭 페이지에 보일 것, 배경) + 홈페이지.
struct TabSettingsView: View {
    var currentURL: URL?

    @AppStorage(SettingsKey.tabsLayout) private var tabsLayout: TabLayout = .card
    @AppStorage(SettingsKey.staleTabThreshold) private var staleThreshold: StaleTabThreshold = .week
    @AppStorage(SettingsKey.closePrivateTabsOnExit) private var closePrivateOnExit = false
    @AppStorage(SettingsKey.newTabBehavior) private var behavior: NewTabBehavior = .startPage
    @AppStorage(SettingsKey.newTabShowsFavorites) private var showsFavorites = true
    @AppStorage(SettingsKey.newTabShowsProtection) private var showsProtection = true
    @AppStorage(SettingsKey.newTabShowsRecent) private var showsRecent = true
    @AppStorage(SettingsKey.homepageKind) private var homepageKind: HomepageKind = .startPage
    @AppStorage(SettingsKey.homepageURL) private var homepageURL = ""

    var body: some View {
        List {
            Section("탭") {
                Picker(selection: $tabsLayout) {
                    ForEach(TabLayout.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("탭 보기", systemImage: "square.on.square")
                }
                Picker(selection: $staleThreshold) {
                    ForEach(StaleTabThreshold.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("오래 안 본 탭 정리", systemImage: "clock.arrow.circlepath")
                }
                Toggle(isOn: $closePrivateOnExit) { Label("시크릿 모드 나갈 때 탭 닫기", systemImage: "eye.slash") }
                    .tint(Color.tiptoeAccent)
            }

            Section {
                Picker("새 탭을 열면", selection: $behavior) {
                    ForEach(NewTabBehavior.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("새 탭을 열면")
            } footer: {
                if behavior == .homepage && homepageKind == .startPage {
                    Text("홈페이지가 새 탭 페이지로 설정돼 있어서 새 탭 페이지가 열려요. 아래 홈페이지에서 웹사이트를 지정하세요.")
                }
            }

            // "홈페이지"인데 홈페이지가 새 탭 페이지면 결국 새 탭 페이지가 열리므로 설정도 보인다.
            if behavior == .startPage || (behavior == .homepage && homepageKind == .startPage) {
                Section("새 탭 페이지에 보일 것") {
                    Toggle(isOn: $showsFavorites) { Label("바로가기", systemImage: "square.grid.2x2") }
                    Toggle(isOn: $showsProtection) { Label("이번 주 보호 현황", systemImage: "chart.bar") }
                    Toggle(isOn: $showsRecent) { Label("최근 방문", systemImage: "clock") }
                }
                .tint(Color.tiptoeAccent)
                NewTabBackgroundSection()
            }

            Section {
                NavigationLink {
                    HomepageSettingsView(currentURL: currentURL)
                } label: {
                    LabeledContent {
                        Text(homepageKind == .website ? (URL(string: homepageURL)?.host() ?? "웹사이트") : "새 탭 페이지")
                    } label: {
                        Label("홈페이지", systemImage: "house")
                    }
                }
            }
        }
        .tint(Color.tiptoeAccent)
        .navigationTitle("탭")
    }
}

/// 설정 > 주소창 · 모양.
struct AddressBarSettingsView: View {
    @AppStorage(SettingsKey.addressBarPosition) private var barPosition: AddressBarPosition = .bottom
    @AppStorage(SettingsKey.barScrollBehavior) private var barScroll: BarScrollBehavior = .hide
    @AppStorage(SettingsKey.appearance) private var appearance: Appearance = .system

    var body: some View {
        List {
            Section("주소창") {
                Picker(selection: $barPosition) {
                    ForEach(AddressBarPosition.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("위치", systemImage: "rectangle.bottomthird.inset.filled")
                }
                Picker(selection: $barScroll) {
                    ForEach(BarScrollBehavior.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("스크롤할 때", systemImage: "arrow.up.and.down.text.horizontal")
                }
            }
            Section {
                Picker(selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("모양", systemImage: "circle.lefthalf.filled")
                }
            }
        }
        .tint(Color.tiptoeAccent)
        .navigationTitle("주소창 · 모양")
    }
}

/// 설정 > 사이트별 설정 · 데이터 관리.
struct SiteAndDataSettingsView: View {
    var body: some View {
        List {
            NavigationLink {
                SiteSettingsListView()
            } label: {
                LabeledContent {
                    Text(SiteSettings.shared.customizedHostCount > 0 ? "\(SiteSettings.shared.customizedHostCount)곳" : "")
                } label: {
                    Label("사이트별 설정", systemImage: "globe")
                }
            }
            NavigationLink {
                DataManagementView()
            } label: {
                Label("데이터 관리", systemImage: "trash")
            }
        }
        .tint(Color.tiptoeAccent)
        .navigationTitle("사이트별 설정 · 데이터 관리")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 설정 > 정보: 버전 정보, 개인정보 처리방침, 라이선스.
struct AboutSettingsView: View {
    let version: String

    var body: some View {
        List {
            NavigationLink {
                AboutTiptoeView(version: version)
            } label: {
                LabeledContent {
                    Text(version)
                } label: {
                    Label("Tiptoe 정보", systemImage: "info.circle")
                }
            }
            NavigationLink {
                PrivacyPolicyView()
            } label: {
                Label("개인정보 처리방침", systemImage: "hand.raised")
            }
            NavigationLink {
                LicensesView()
            } label: {
                Label("라이선스 · 오픈소스 고지", systemImage: "doc.text")
            }
        }
        .tint(Color.tiptoeAccent)
        .navigationTitle("정보")
    }
}
