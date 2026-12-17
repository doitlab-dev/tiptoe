import SwiftUI

/// 빈 탭에 보이는 시작 화면. 첫 행동은 검색, 그다음 바로가기. 시크릿 탭이면 안내 화면.
struct NewTabPage: View {
    let tab: BrowserTab
    let store: TabStore
    /// 검색창을 눌렀을 때 (주소창에 포커스).
    var onSearch: () -> Void = {}
    /// "전체 보기"를 눌렀을 때 (보관함 > 기록).
    var onShowHistory: () -> Void = {}

    @Environment(LibraryStore.self) private var library
    @AppStorage(SettingsKey.newTabBehavior) private var behavior: NewTabBehavior = .startPage
    @AppStorage(SettingsKey.homepageKind) private var homepageKind: HomepageKind = .startPage
    @AppStorage(SettingsKey.newTabShowsFavorites) private var showsFavorites = true
    @AppStorage(SettingsKey.newTabShowsProtection) private var showsProtection = true
    @AppStorage(SettingsKey.newTabShowsRecent) private var showsRecent = true
    @State private var isProtectionExpanded = false
    @State private var isShowingReport = false
    /// 새 탭의 '기본 브라우저로 설정' 안내를 닫았는지. 닫으면 다시 띄우지 않는다(설정 맨 위 카드는 그대로).
    @AppStorage("newTab.defaultBrowserCardDismissed") private var defaultBrowserCardDismissed = false
    @AppStorage(NewTabBackground.versionKey) private var backgroundVersion = 0
    @AppStorage(NewTabBackground.choiceKey) private var backgroundChoice = ""
    @State private var isPickingBackground = false
    @Environment(\.colorScheme) private var colorScheme
    private let stats = ProtectionStats.shared

    var body: some View {
        Group {
            if tab.isPrivate {
                // 가로 화면·큰 글씨에서 잘리지 않게 스크롤되게 한다.
                ScrollView { privateIntro }
                    .scrollBounceBehavior(.basedOnSize)
            } else if behavior == .blank {
                Color.clear
            } else {
                regular
                    // 기본 배경은 밝거나 어둡게 정해져 있어 글자·카드도 그에 맞춘다(밝은 그림 위 흰 글씨가 안 읽히지 않게).
                    .environment(\.colorScheme, forcedScheme ?? colorScheme)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { background.ignoresSafeArea() }
        // 오른쪽 아래(주소창 위) "배경" 버튼: 다른 브라우저의 새 탭 꾸미기와 같은 자리(12/16 사용자 요청).
        .overlay(alignment: .bottomTrailing) {
            if showsStartPage {
                Button { isPickingBackground = true } label: {
                    Label("배경", systemImage: "photo")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .tiptoeGlass(in: Capsule(), interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .environment(\.colorScheme, forcedScheme ?? colorScheme)
                .padding(.trailing, 16)
                .padding(.bottom, 12)
                .accessibilityLabel("새 탭 배경 바꾸기")
            }
        }
        .sheet(isPresented: $isShowingReport) {
            ProtectionReportView()
        }
        #if DEBUG
        .task {
            // -reportShow: 주간 보호 리포트를 바로 연다(시뮬레이터 확인용, 빈 통계면 예시 값을 넣는다).
            guard ProcessInfo.processInfo.arguments.contains("-reportShow") else { return }
            let stats = ProtectionStats.shared
            if stats.weekDomainCount == 0 {
                stats.record(120, domains: ["ads.doubleclick.net": 48, "www.google-analytics.com": 31, "pixel.facebook.com": 22,
                                            "ad.criteo.com": 12, "tr.ads.co.kr": 7])
                stats.recordCleaned(9)
                stats.recordUpgrade(); stats.recordUpgrade()
            }
            try? await Task.sleep(for: .seconds(1))
            isShowingReport = true
        }
        #endif
        .sheet(isPresented: $isPickingBackground) {
            NavigationStack {
                NewTabBackgroundPicker { isPickingBackground = false }
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// 시크릿이 아니고 새 탭 페이지를 보여 줄 때.
    private var showsStartPage: Bool {
        !tab.isPrivate && (behavior == .startPage || (behavior == .homepage && homepageKind == .startPage))
    }

    private var currentBackground: NewTabBackground.Current {
        NewTabBackground.current(choice: backgroundChoice, version: backgroundVersion)
    }

    /// 기본 배경을 골랐으면 그 배경의 밝기, 아니면 시스템 모양 그대로.
    private var forcedScheme: ColorScheme? {
        guard showsStartPage, case .preset(let preset) = currentBackground else { return nil }
        return preset.isDark ? .dark : .light
    }

    /// 시크릿은 검정, 새 탭 페이지는 고른 배경(사진이면 글씨가 읽히도록 바탕색을 반투명하게 덮는다).
    @ViewBuilder
    private var background: some View {
        if tab.isPrivate {
            Color.black
        } else if showsStartPage {
            NewTabBackgroundView(current: currentBackground, photoVersion: backgroundVersion)
                .accessibilityHidden(true)
        } else {
            Color(.systemGroupedBackground)
        }
    }

    // MARK: - 일반

    private var regular: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(spacing: 18) {
                    HStack(spacing: 10) {
                        Image("TiptoeSymbol")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 48, height: 48)
                            .accessibilityHidden(true)
                        Image("TiptoeWordmark")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 32)
                            .padding(.top, 4)
                            .accessibilityLabel("Tiptoe")
                    }
                    searchField
                    if showsDefaultBrowserCard { defaultBrowserCard }
                }
                .padding(.top, 12)

                if showsFavorites { ShortcutsGrid { tab.load($0) } }
                if showsProtection && stats.weekTotal > 0 { protectionRow }
                if showsRecent { recentSection }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// 기본 브라우저가 아니면 새 탭에도 한 번 안내한다. 예전에는 메뉴 > 설정 맨 위에만 있어 찾기 어려웠다(12/3 사용자).
    private var showsDefaultBrowserCard: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-defaultBrowserCard") { return true }
        if DemoSites.isEnabled { return false }  // 스토어 스크린샷에는 안내 카드를 넣지 않는다
        #endif
        return DefaultBrowserStatus.shared.isDefault == false && !defaultBrowserCardDismissed
    }

    private var defaultBrowserCard: some View {
        HStack(spacing: 12) {
            Image("TiptoeSymbol")
                .resizable()
                .scaledToFit()
                .padding(4)
                .frame(width: 40, height: 40)
                .background(Color(red: 0.992, green: 0.969, blue: 0.949), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("기본 브라우저로 설정")
                    .font(.subheadline.weight(.semibold))
                Text("링크를 Tiptoe에서 열어요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { DefaultBrowserStatus.shared.openSystemSettings() } label: {
                // 알약 전체를 누를 수 있게 여백·배경을 label 안에 둔다. 큰 글씨에서도 잘리지 않게 최소 높이만.
                Text("설정")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tiptoeAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 32)
                    .background(Color.tiptoeAccent.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            Button {
                withAnimation(.snappy(duration: 0.25)) { defaultBrowserCardDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("안내 닫기")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .transition(.opacity)
    }

    private var searchField: some View {
        Button(action: onSearch) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text("검색어 또는 주소")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 18)
            .frame(height: 52)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("검색어 또는 주소 입력")
    }

    /// 보호 현황은 한 줄 요약. 누르면 요일별 막대를 펼친다.
    private var protectionRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isProtectionExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    ProtectionMark(size: 17)
                    Text("이번 주 약 \(stats.weekTotal.formatted())개를 막았어요")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isProtectionExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isProtectionExpanded ? "펼침" : "접힘")

            if isProtectionExpanded {
                let week = stats.thisWeek
                let peak = max(week.map(\.count).max() ?? 1, 1)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(week, id: \.label) { day in
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(day.isToday ? Color.tiptoeAccent : Color.tiptoeAccent.opacity(0.25))
                                .frame(height: max(4, CGFloat(day.count) / CGFloat(peak) * 30))
                            Text(day.label).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 46, alignment: .bottom)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("요일별 막은 수")
                .transition(.opacity)
                Text("막은 수는 실패한 요청을 세는 근사치예요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    isShowingReport = true
                } label: {
                    HStack {
                        Text("주간 리포트 보기")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tiptoeAccent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var recentSection: some View {
        let recent = library.recentVisits(limit: 4)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("최근 방문")
                        .font(.title3.bold())
                    Spacer()
                    Button("전체 보기", action: onShowHistory)
                        .font(.subheadline)
                        .foregroundStyle(Color.tiptoeAccent)
                        .frame(minHeight: 44)
                }
                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
                        Button {
                            if let url = entry.url { tab.load(url) }
                        } label: {
                            SiteRow(favicon: FaviconLoader.shared.cachedIcon(for: entry.url), host: entry.host,
                                    title: entry.title, subtitle: entry.host)
                        }
                        .buttonStyle(.plain)
                        if index < recent.count - 1 {
                            Divider().padding(.leading, 58)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 시크릿

    private var privateIntro: some View {
        VStack(alignment: .leading, spacing: 28) {
            Image(systemName: "eye.slash")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 72, height: 72)
                .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("시크릿 탭")
                    .font(.largeTitle.bold())
                Text("시크릿 탭을 모두 닫으면 방문 기록, 쿠키, 사이트 데이터가 지워져요. 일반 탭과는 로그인을 공유하지 않아요.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
            }

            VStack(alignment: .leading, spacing: 16) {
                point("기록을 남기지 않아요", "방문 기록·보관함에 저장되지 않아요")
                point("광고·추적기 차단은 그대로", "일반 탭과 같은 보호가 적용돼요")
                point("인터넷 사업자나 사이트에는 보일 수 있어요", "시크릿 탭은 IP 주소를 숨기지 않아요")
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 110)
    }

    private func point(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.tiptoeAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// 파비콘 + 제목 + 부제 한 줄. 새 탭 페이지·주소 제안·보관함에서 같이 쓴다.
struct SiteRow<Trailing: View>: View {
    let favicon: UIImage?
    let host: String?
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            FaviconView(image: favicon, host: host, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }
}

extension SiteRow where Trailing == EmptyView {
    init(favicon: UIImage?, host: String?, title: String, subtitle: String) {
        self.init(favicon: favicon, host: host, title: title, subtitle: subtitle) { EmptyView() }
    }
}
