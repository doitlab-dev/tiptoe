import SwiftUI

/// 앱의 루트. 탭 저장소를 들고, 선택된 탭의 브라우저 화면과 탭 화면을 오간다.
struct BrowserView: View {
    let store: TabStore
    @State private var isShowingTabs = false
    @State private var isScanningQR = false
    @State private var scannedQR: String?
    @State private var showsPrivateTabs = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad 넓은 화면의 왼쪽 탭 사이드바를 보이는지(기억).
    @AppStorage("ipad.sidebarVisible") private var sidebarVisible = true
    /// iPad 넓은 화면인지. iPhone Pro Max·Plus도 가로로 돌리면 regular가 되는데, 그때 사이드바가 튀어나와
    /// 웹 화면 폭이 갑자기 줄고(영상 전체 화면에서 돌아올 때 포함) 탭 버튼이 사이드바 토글로 바뀌었다(12/14 사용자 보고).
    private var isWideiPad: Bool { sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad }
    private var showsSidebar: Bool { isWideiPad && sidebarVisible }
    @AppStorage(SettingsKey.appearance) private var appearance: Appearance = .system
    @AppStorage(NewTabBackground.choiceKey) private var backgroundChoice = ""
    @AppStorage(NewTabBackground.versionKey) private var backgroundVersion = 0
    @AppStorage(SettingsKey.newTabBehavior) private var newTabBehavior: NewTabBehavior = .startPage
    @AppStorage(SettingsKey.homepageKind) private var homepageKind: HomepageKind = .startPage

    /// 새 탭 페이지에 기본 배경(밝음·어두움이 정해진)을 깔았으면 창 전체(상태바·하단 바 포함)를 그 밝기로 맞춘다.
    /// 새 탭 내용만 바꾸면 라이트 모드에서 어두운 배경 위 상태바 글자가 안 보였다(12/16 리뷰).
    private var newTabStyle: UIUserInterfaceStyle? {
        guard !isShowingTabs, let tab = store.selectedTab, !tab.isPrivate, tab.url == nil, !tab.isLoading,
              newTabBehavior == .startPage || (newTabBehavior == .homepage && homepageKind == .startPage),
              case .preset(let preset) = NewTabBackground.current(choice: backgroundChoice, version: backgroundVersion)
        else { return nil }
        return preset.isDark ? .dark : .light
    }

    private var wantsDark: Bool {
        isShowingTabs ? showsPrivateTabs : (store.selectedTab?.isPrivate == true)
    }

    private var appearanceKey: String { "\(wantsDark)-\(appearance.rawValue)-\(newTabStyle?.rawValue ?? -1)" }

    /// 잠금 화면을 보일지 정하는 값들이 바뀌면 다시 판단한다.
    private var lockKey: String {
        let lock = AppLock.shared
        return "\(lock.mode.rawValue)|\(lock.isAppLocked)|\(lock.isPrivateUnlocked)|\(store.isShowingPrivateContent)|\(store.selectedTab?.isPrivate == true)"
    }

    var body: some View {
        HStack(spacing: 0) {
            // iPad 넓은 화면: 왼쪽 탭 사이드바(Arc·Zen식). 웹 화면은 그대로 두고 옆에 붙였다 뗀다.
            if showsSidebar {
                TabSidebar(store: store, showsPrivate: $showsPrivateTabs) {
                    withAnimation(.snappy) { sidebarVisible = false }
                }
                .frame(width: 290)
                .transition(.move(edge: .leading))
                Divider().ignoresSafeArea()
            }
            ZStack {
                if let tab = store.selectedTab {
                    // BrowserScreen은 탭이 바뀌어도 같은 화면을 유지한다(안의 웹뷰 틀도 유지 — 터치 중 교체 크래시 방지).
                    BrowserScreen(tab: tab, store: store) {
                        if isWideiPad {
                            // iPad: 탭 버튼은 사이드바를 보이고 숨긴다.
                            showsPrivateTabs = tab.isPrivate
                            withAnimation(.snappy) { sidebarVisible.toggle() }
                            return
                        }
                        showsPrivateTabs = tab.isPrivate
                        Task {
                            await tab.captureSnapshot()
                            isShowingTabs = true
                        }
                    }
                }
            }
        }
        .onChange(of: store.selectedTab?.isPrivate) { _, isPrivate in
            if let isPrivate, showsSidebar { showsPrivateTabs = isPrivate }
        }
        // 모양은 창 단위로 정한다. SwiftUI preferredColorScheme은 다크로 한 번 바뀐 뒤 nil(시스템)로
        // 돌려도 어두운 채로 남는 문제가 있어서 쓰지 않는다. 시크릿(탭 화면에서 시크릿 목록 포함)은 항상 어둡게.
        .onChange(of: appearanceKey, initial: true) { WindowAppearance.apply(wantsDark ? .dark : (newTabStyle ?? appearance.interfaceStyle)) }
        // 시크릿 내용이 보이는 중: 시크릿 탭·탭 화면의 시크릿 목록·iPad 사이드바의 시크릿 목록(앱 잠금·앱 전환 가림막 기준).
        .onChange(of: wantsDark || (showsSidebar && showsPrivateTabs), initial: true) { _, showing in store.isShowingPrivateContent = showing }
        .fullScreenCover(isPresented: $isShowingTabs) {
            TabSwitcherView(store: store, showsPrivate: $showsPrivateTabs)
        }
        // 앱 잠금(설정 > 개인정보): 별도 창으로 맨 위에(`AppLockWindow`). 웹뷰는 그대로 둔다.
        .onChange(of: lockKey, initial: true) {
            let lock = AppLock.shared
            AppLockWindow.update(
                show: lock.needsLock(showingPrivate: store.isShowingPrivateContent || store.selectedTab?.isPrivate == true),
                isPrivateOnly: lock.mode == .privateOnly) {
                    if let normal = store.tabs.last(where: { !$0.isPrivate }) { store.select(normal) } else { store.newTab() }
                    isShowingTabs = false
                    showsPrivateTabs = false
                    store.isShowingPrivateContent = false
                }
        }
        .task { await ContentBlocker.shared.prepare() }
        // 광고 목록이 붙는 즉시(나머지 목록을 기다리지 않고) 규칙 없이 열린 페이지를 다시 불러온다.
        .onChange(of: ContentBlocker.shared.isAdsReady) { _, ready in
            guard ready else { return }
            for tab in store.tabs { tab.reloadIfLoadedBeforeBlocker() }
        }
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.snappy) { store.checkStaleTabs() }
        }
        // 위젯·제어 센터·단축어(`QuickActions`). 앱이 막 켜졌으면 화면이 뜬 뒤 쌓인 것부터.
        .onAppear { handleQuickActions() }
        .onReceive(NotificationCenter.default.publisher(for: QuickActionInbox.notification)) { _ in handleQuickActions() }
        .sheet(isPresented: $isScanningQR, onDismiss: {
            guard let text = scannedQR else { return }
            scannedQR = nil
            // 지금 보던 모드(일반/시크릿)를 따른다: 시크릿 중에 연 QR이 일반 기록에 남지 않게(12/17 리뷰).
            let isPrivate = store.selectedTab?.isPrivate == true
            Task { await QRScannerSheet.handle(text) { url in store.newTab(url: url, isPrivate: isPrivate) } }
        }) {
            QRScannerSheet { scannedQR = $0 }
        }
        #if DEBUG
        .task { await DebugLaunch.run(store: store, showTabs: { isShowingTabs = true }) }
        #endif
    }

    private func handleQuickActions() {
        let actions = QuickActionInbox.takeAll()
        guard !actions.isEmpty else { return }
        // 잠겨 있으면 푼 뒤에(시크릿 탭·검색이 잠금 뒤에서 열리지 않게).
        AppLock.shared.runWhenUnlocked {
            for action in actions { perform(action) }
        }
    }

    private func perform(_ action: QuickAction) {
        let wasShowingTabs = isShowingTabs
        isShowingTabs = false
        // 검색·주소 열기는 지금 보던 모드를 따른다(시크릿 중이면 시크릿 탭으로).
        let inPrivate = store.selectedTab?.isPrivate == true
        switch action {
        case .newTab:
            store.newTab()
            store.wantsAddressFocus = true
        case .privateTab:
            store.newTab(isPrivate: true)
            // 시크릿 잠금이 걸려 있으면 잠금 창 뒤에서 키보드를 올리지 않는다(12/17 리뷰). 풀면 바로 입력하면 된다.
            if !AppLock.shared.needsLock(showingPrivate: true) { store.wantsAddressFocus = true }
        case .search(let query):
            if let url = AddressResolver.resolve(query) { store.newTab(url: url, isPrivate: inPrivate) }
        case .open(let url):
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
            store.newTab(url: url, isPrivate: inPrivate)
        case .scanQR:
            guard QRScannerSheet.isAvailable else { store.offerNotice("이 기기에서는 QR 코드를 읽을 수 없어요"); return }
            // 탭 화면(전체 화면)이 닫히는 중에 시트를 띄우면 안 뜬다: 닫힌 뒤에.
            let wait = wasShowingTabs ? 600 : 0
            Task {
                try? await Task.sleep(for: .milliseconds(wait))
                isScanningQR = true
            }
        }
    }
}

/// 웹페이지 뷰 + 한 줄 유리 바(주소창 · 새 탭 · 탭 · 메뉴).
/// 뒤로/앞으로는 가장자리 스와이프와 메뉴로 처리한다.
struct BrowserScreen: View {
    let tab: BrowserTab
    let store: TabStore
    let onShowTabs: () -> Void

    @AppStorage(SettingsKey.addressBarPosition) private var barPosition: AddressBarPosition = .bottom
    @AppStorage(SettingsKey.barScrollBehavior) private var barScroll: BarScrollBehavior = .hide
    @Environment(LibraryStore.self) private var library
    @State private var addressText = ""
    @FocusState private var isEditingAddress: Bool
    @State private var isShowingMenu = false
    @State private var isShowingSiteSheet = false
    @State private var readerArticle: ReaderArticle?
    @State private var isShowingDownloads = false
    @State private var isShowingSettings = false
    /// 메뉴의 설정 칸에서 바로 여는 설정 화면.
    @State private var settingsPage: SettingsPage?
    /// 열 보관함 화면(북마크/기록). sheet(isPresented:) + 별도 플래그는 시트가 예전 값을 읽어 늘 북마크로 열렸다.
    @State private var libraryRequest: LibraryView.Section?
    /// 메뉴 시트가 닫힌 직후에 할 일 (설정 열기 등). 고정 대기 없이 닫히자마자 실행한다.
    @State private var afterMenu: (() -> Void)?
    /// 하단 바를 좌우로 미는 중인 거리 (탭 넘기기).
    @State private var swipeOffset: CGFloat = 0
    @GestureState private var isSwipingBar = false
    /// 바가 펼쳐져 있을 때의 높이. 스크롤로 바가 숨어도 웹페이지 여백은 이 값으로 유지한다(접힘↔펼침 반복 방지).
    @State private var expandedBarHeight: CGFloat = 0
    /// 웹페이지를 바 밑까지 깔지 (고정 메뉴가 바 쪽 끝에 없을 때만).
    /// iOS 26+는 항상 바 밑까지 깔고 `obscuredContentInsets`로 바 자리를 알린다(사이트 고정 요소를 WebKit이 바 위로 올림).
    /// 그 전 버전은 고정 메뉴가 바 쪽 끝에 있을 때만 바 앞에서 페이지를 끝낸다.
    private var underBar: Bool {
        if BrowserTab.usesObscuredInsets { return true }
        return barPosition == .bottom ? !tab.hasFixedBottomBar : !tab.hasFixedTopBar
    }
    /// 바(+카드) 영역 높이. 웹페이지 스크롤 여백으로 쓴다.
    @State private var barAreaHeight: CGFloat = 0
    #if DEBUG
    @State private var debugPage: DebugPage?
    #endif

    private var isBlank: Bool { tab.url == nil && !tab.isLoading }

    /// 웹페이지 크기를 정하는 쪽의 "바 자리 비움". 바 뒤로 페이지를 깔지 않는 사이트(하단 고정 메뉴, Gmail 등)는
    /// 바가 접히고 펼쳐질 때 웹페이지 높이가 바뀐다. 스크롤 도중에 높이가 바뀌면 페이지가 다시 배치되며
    /// 손을 뗄 때 손가락 아래 항목이 눌린다(11/30 실기기, Gmail 목록). 그래서 스크롤이 멈춘 뒤에만 따라간다.
    /// 바 자체(보이기·숨기기)는 `barHidesSpace`로 바로 바뀐다.
    @State private var settledHidesSpace = false
    private var layoutHidesSpace: Bool { underBar ? barHidesSpace : settledHidesSpace }

    /// 하드웨어 키보드 단축키(iPad). 보이지 않는 버튼에 붙여 둔다. ⌘를 누르고 있으면 iPadOS가 목록을 보여 준다.
    private var keyboardShortcuts: some View {
        let sameMode = store.tabs(isPrivate: tab.isPrivate)
        return Group {
            Button("새 탭") { store.newTab(groupID: tab.isPrivate ? nil : tab.groupID, isPrivate: tab.isPrivate) }.keyboardShortcut("t", modifiers: .command)
            Button("새 시크릿 탭") { store.newTab(isPrivate: true) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("탭 닫기") { store.closeByUser(tab) }.keyboardShortcut("w", modifiers: .command)
            Button("주소 입력") { isEditingAddress = true }.keyboardShortcut("l", modifiers: .command)
            Button("새로고침") { tab.reload() }.keyboardShortcut("r", modifiers: .command)
            Button("뒤로") { tab.goBack() }.keyboardShortcut("[", modifiers: .command)
            Button("앞으로") { tab.goForward() }.keyboardShortcut("]", modifiers: .command)
            Button("페이지에서 찾기") { tab.showFindInPage() }.keyboardShortcut("f", modifiers: .command)
            Button("다음 탭") { if let next = store.adjacentTab(to: tab, offset: 1) { store.select(next) } }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("이전 탭") { if let prev = store.adjacentTab(to: tab, offset: -1) { store.select(prev) } }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Button("닫은 탭 다시 열기") {
                // 떠 있는 안내가 "실행 취소"(닫은 탭)일 때만. PDF·새 탭 안내의 "열기·보기"는 누르지 않는다.
                if store.undoOffer?.actionTitle == TabStore.UndoOffer.undoTitle { store.performUndo() }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            ForEach(1...9, id: \.self) { number in
                Button("\(number)번째 탭") {
                    // ⌘9는 마지막 탭(사파리와 같게).
                    let target = number == 9 ? sameMode.last : (sameMode.indices.contains(number - 1) ? sameMode[number - 1] : nil)
                    if let target { store.select(target) }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// 바가 숨고 카드도 없을 때만 바 자리를 비운다.
    private var barHidesSpace: Bool {
        tab.isBarCollapsed && !isEditingAddress && !hasCards
    }

    /// 바 옆에 카드(실행 취소·HTTPS·앱 이동·탭 정리·요소 숨기기)가 떠 있는지. 떠 있으면 바를 숨기지 않는다.
    private var hasCards: Bool {
        tab.isPicking || tab.pendingAppURL != nil || tab.httpsFailedURL != nil
            || (store.staleSuggestion != nil && !tab.isPrivate) || store.undoOffer != nil
    }

    var body: some View {
        ZStack {
            // 웹페이지는 상태바 아래에서 시작해 하단 바 위에서 끝난다(safeAreaInset이 바 높이만큼 비워 준다).
            // 페이지 밑까지 깔면 사이트의 고정 머리글·하단 메뉴가 아일랜드나 바에 가려진다(유튜브 등).
            // 웹페이지는 바 밑까지 깔아 유리 바 뒤로 내용이 비치게 한다.
            // 대신 바 높이만큼 스크롤 여백(contentInset)을 줘서 페이지 끝·고정 메뉴가 바에 가려지지 않게 한다.
            // 단, 그쪽 끝에 고정 메뉴가 있는 페이지(유튜브 하단 탭 등)는 바 앞에서 끝낸다(공개 API로는 고정 요소를 올릴 수 없음).
            WebViewHost(webView: tab.webView)
                // 바 쪽 끝만 화면 끝까지 깐다. 반대쪽(하단 바일 때 상태바)까지 깔면 iOS 26 실기기에서 페이지 맨 위가 상태바 높이만큼
                // 고정 머리글 밑으로 밀려 잘렸다(12/14 사용자 보고, iPhone 13: 유튜브·머리글 있는 사이트 전부. iOS 27 시뮬레이터는 정상).
                // 상태바 뒤는 아래 .background의 페이지 맨 위 색으로 채운다(Safari가 맨 위에서 보이는 모습과 같게).
                .ignoresSafeArea(.container, edges: underBar ? (barPosition == .bottom ? .bottom : .top) : [])
                // 키보드가 올라와도 웹뷰 크기는 그대로 둔다(Safari처럼). 키보드는 WebKit이 직접 피한다.
                // 웹뷰를 줄이면 페이지가 다시 배치되며 유튜브 검색창이 닫히고 뒤의 쇼츠가 눌렸다(12/14 사용자 보고).
                .ignoresSafeArea(.keyboard)

            if isBlank {
                NewTabPage(tab: tab, store: store,
                           onSearch: { isEditingAddress = true },
                           onShowHistory: { libraryRequest = .history })
                    .transition(.opacity)
            }

            if isEditingAddress {
                AddressSuggestions(query: addressText, current: tab, store: store) { url in
                    tab.load(url)
                    isEditingAddress = false
                }
                .transition(.opacity)
            }
        }
        // 상태바·바 뒤 영역은 사이트 대표 색으로 채운다.
        .background(Color(uiColor: tab.pageColor ?? .systemBackground).ignoresSafeArea())
        .background { keyboardShortcuts }
        .safeAreaInset(edge: barPosition == .bottom ? .bottom : .top, spacing: 0) {
            VStack(spacing: 10) {
                if barPosition == .bottom { cards }
                bar
                if barPosition == .top { cards }
            }
            // 스크롤로 바가 숨으면 바 자리를 비워 웹페이지가 그만큼 늘어난다.
            // '작은 주소 표시'면 알약 높이만큼 남긴다.
            // 스크롤 중이라 웹페이지 크기는 그대로(자리 비움)인데 바가 다시 나온 경우(위로 스크롤)에는
            // 바를 페이지 위에 겹쳐 그린다: 바가 화면 밖으로 밀려 있다가 스크롤이 멈춘 뒤 튀어나오지 않게(12/1 리뷰).
            .frame(height: layoutHidesSpace ? (barScroll == .compact ? Self.pillHeight : 0) : nil,
                   // 자리를 다시 펼칠 때(높이 0→바 높이)도 아래 정렬을 유지해 바가 제자리에 있게 한다.
                   alignment: barScroll == .compact || !barHidesSpace
                       ? (barPosition == .bottom ? .bottom : .top)
                       : (barPosition == .bottom ? .top : .bottom))
            .animation(.snappy(duration: 0.28), value: layoutHidesSpace)
            .animation(.snappy(duration: 0.28), value: barHidesSpace)
            .animation(.snappy(duration: 0.3), value: tab.pendingAppURL)
            .animation(.snappy(duration: 0.3), value: tab.httpsFailedURL)
            .animation(.snappy(duration: 0.3), value: store.staleSuggestion)
            .animation(.snappy(duration: 0.3), value: store.undoOffer)
            .animation(.snappy(duration: 0.3), value: tab.isPicking)
            .animation(.snappy(duration: 0.2), value: tab.pickSelection)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                barAreaHeight = $0
                // 카드(알림·실행 취소 등)가 떠 있을 때의 높이는 바 높이로 기억하지 않는다(카드가 사라진 뒤 여백이 커진 채 남았다).
                if !layoutHidesSpace && !hasCards { expandedBarHeight = $0 }
            }
        }
        // 웹페이지 입력칸의 키보드일 때는 바를 키보드 위로 올리지 않는다(Safari처럼 키보드 뒤에 둔다).
        // 올리면 바가 입력칸·검색 결과를 덮는다. 주소를 입력할 때만 바가 키보드 위로 온다.
        .ignoresSafeArea(.keyboard, edges: isEditingAddress ? [] : .bottom)
        .onChange(of: barHidesSpace, initial: true) { _, hides in
            if !tab.isUserScrolling { settledHidesSpace = hides }
        }
        .onChange(of: tab.isUserScrolling) { _, scrolling in
            if !scrolling { settledHidesSpace = barHidesSpace }
        }
        .onChange(of: tab.id) { settledHidesSpace = barHidesSpace }
        // 소리 나는 영상이 재생되는 동안은 화면이 자동으로 꺼지지 않게(Safari·유튜브 앱처럼, 12/15 사용자 보고: 쇼츠 보다가 잠김).
        .onChange(of: tab.hasPlayingVideo, initial: true) { _, playing in
            UIApplication.shared.isIdleTimerDisabled = playing
        }
        .onChange(of: "\(barAreaHeight)-\(underBar)-\(barPosition.rawValue)-\(tab.id)-\(settledHidesSpace)", initial: true) {
            if BrowserTab.usesObscuredInsets {
                // 바가 덮는 만큼을 WebKit에 알린다. 접힘·펼침은 스크롤이 멈춘 뒤의 값으로만 바꾼다(스크롤 중 다시 배치 → 오터치 방지).
                let covered = settledHidesSpace ? (barScroll == .compact ? Self.pillHeight : 0) : max(barAreaHeight, expandedBarHeight)
                tab.setObscuredInset(covered, atTop: barPosition == .top)
                return
            }
            // 바가 숨어도 여백은 펼친 높이로 유지한다: 여백이 줄면 페이지 끝 판정이 바뀌어 바가 다시 튀어나오기 때문.
            tab.setBarInset(underBar ? max(barAreaHeight, expandedBarHeight) : 0, atTop: barPosition == .top)
        }
        .animation(.snappy(duration: 0.25), value: isEditingAddress)
        .onChange(of: tab.url) { _, newURL in
            if !isEditingAddress { addressText = newURL?.displayHost ?? "" }
        }
        .onChange(of: isEditingAddress) { _, editing in
            // 편집할 때 보이는 주소도 추적 파라미터를 뺀 것(여기서 복사해 가는 경우가 많다).
            addressText = editing ? (tab.url.map { TrackingParameters.shareable($0).absoluteString } ?? "") : (tab.url?.displayHost ?? "")
        }
        .onAppear {
            addressText = tab.url?.displayHost ?? ""
        }
        // 탭이 바뀌면 화면을 새로 만들지 않고 입력 상태만 초기화한다.
        .onChange(of: tab.id) {
            isEditingAddress = false
            addressText = tab.url?.displayHost ?? ""
        }
        #if DEBUG
        .task {
            guard let screen = DebugLaunch.screen else { return }
            try? await Task.sleep(for: .seconds(4))
            switch screen {
            case "menu": isShowingMenu = true
            case "site": isShowingSiteSheet = true
            case "settings": isShowingSettings = true
            case "library": libraryRequest = .bookmarks
            case "data", "privacy", "licenses", "about", "newtabsettings", "homepage", "search": debugPage = DebugPage(id: screen)
            case "address":
                isEditingAddress = true
                try? await Task.sleep(for: .milliseconds(400))
                addressText = "swift"
            case "appcard": tab.pendingAppURL = URL(string: "shopapp://item/1")
            case "collapsed":
                for _ in 0..<60 where tab.url == nil || tab.isLoading { try? await Task.sleep(for: .milliseconds(500)) }
                tab.isBarCollapsed = true
            case "pickertwice":
                for _ in 0..<60 where tab.url == nil || tab.isLoading { try? await Task.sleep(for: .milliseconds(500)) }
                try? await Task.sleep(for: .seconds(1))
                for ratio in [0.3, 0.75] {
                    tab.startPicking()
                    try? await Task.sleep(for: .seconds(1))
                    _ = try? await tab.webView.callAsyncJavaScript(
                        "const x = innerWidth * (r < 0.2 ? 0.85 : 0.5), y = innerHeight * r; document.elementFromPoint(x, y).dispatchEvent(new MouseEvent('click', {clientX: x, clientY: y, bubbles: true}));",
                        arguments: ["r": ratio], contentWorld: ElementPicker.world)
                    try? await Task.sleep(for: .seconds(1))
                    NSLog("[Picker] round %.2f picking=%@ selection=%@", ratio, tab.isPicking ? "yes" : "no", String(describing: tab.pickSelection))
                    await tab.commitPick()
                    try? await Task.sleep(for: .seconds(1.5))
                    NSLog("[Picker] rules now: %@", String(describing: HiddenElements.shared.rules(for: tab.url?.host()).map(\.selector)))
                }
            case "picker", "pickercommit":
                // 페이지 로드 뒤 요소 숨기기 → 화면 가운데를 누른 것처럼 → 범위 한 단계 키우기 (→ 숨기기)
                for _ in 0..<60 where tab.url == nil || tab.isLoading { try? await Task.sleep(for: .milliseconds(500)) }
                try? await Task.sleep(for: .seconds(1))
                tab.startPicking()
                NSLog("[Picker] started: %@", tab.isPicking ? "yes" : "no")
                try? await Task.sleep(for: .seconds(1))
                // 스토어 스크린샷(-demoSite)은 위쪽 광고 배너를 고른다.
                _ = try? await tab.webView.callAsyncJavaScript(
                    "const ad = document.querySelector('.ad .b'); const rc = ad && ad.getBoundingClientRect(); const x = rc ? rc.left + rc.width / 2 : innerWidth / 2, y = rc ? rc.top + rc.height / 2 : innerHeight * r; document.elementFromPoint(x, y).dispatchEvent(new MouseEvent('click', {clientX: x, clientY: y, bubbles: true}));",
                    arguments: ["r": DemoSites.isEnabled ? 0.15 : 0.4], contentWorld: ElementPicker.world)
                try? await Task.sleep(for: .seconds(1))
                NSLog("[Picker] selection: %@", String(describing: tab.pickSelection))
                tab.setPickLevel(1)
                if screen == "pickercommit" {
                    try? await Task.sleep(for: .seconds(2))
                    await tab.commitPick()
                    NSLog("[Picker] rules: %@", String(describing: HiddenElements.shared.rules(for: tab.url?.host()).map(\.selector)))
                    try? await Task.sleep(for: .seconds(2))
                    tab.reload()
                }
            default: break
            }
        }
        #endif
        .onChange(of: store.wantsAddressFocus, initial: true) { _, wants in
            guard wants else { return }
            store.wantsAddressFocus = false
            Task {
                // 새 탭 화면이 자리 잡은 뒤에 키보드를 올린다.
                try? await Task.sleep(for: .milliseconds(350))
                isEditingAddress = true
            }
        }
        .sheet(isPresented: $isShowingMenu, onDismiss: {
            let action = afterMenu
            afterMenu = nil
            action?()
        }) {
            MenuSheet(
                tab: tab,
                runAfterDismiss: { afterMenu = $0 },
                onNewPrivateTab: { store.newTab(isPrivate: true) },
                onShowLibrary: { libraryRequest = .bookmarks },
                onShowDownloads: { isShowingDownloads = true },
                onShowSettingsPage: { settingsPage = $0 },
                onShowSiteSheet: { isShowingSiteSheet = true },
                onShowReader: { openReader() },
                onEraseTrail: { scope in
                    isEditingAddress = false
                    Task {
                        await TrailEraser.erase(scope, tabs: store, library: library)
                        store.offerNotice("흔적을 지웠어요")
                    }
                }
            )
        }
        #if DEBUG
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-readerShow") else { return }
            try? await Task.sleep(for: .seconds(7))
            openReader()
        }
        #endif
        // 탭이 바뀌면(시크릿 잠금의 '일반 탭으로' 등) 읽던 본문을 닫는다: 시크릿 본문이 일반 탭 위에 남지 않게(12/17 리뷰).
        .onChange(of: store.selectedTab?.id) { readerArticle = nil }
        .fullScreenCover(item: $readerArticle) { article in
            ReaderView(article: article, isPrivate: tab.isPrivate) { url in tab.load(url) }
        }
        .sheet(isPresented: $isShowingSiteSheet) {
            SiteSheet(tab: tab)
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView(currentURL: tab.url)
        }
        .sheet(item: $settingsPage) { page in
            SettingsPageSheet(page: page, currentURL: tab.url)
        }
        .sheet(isPresented: $isShowingDownloads) {
            DownloadsView()
        }
        #if DEBUG
        .sheet(item: $debugPage) { page in
            NavigationStack {
                switch page.id {
                case "data": DataManagementView()
                case "privacy": PrivacyPolicyView()
                case "licenses": LicensesView()
                case "newtabsettings": TabSettingsView(currentURL: tab.url)
                case "homepage": HomepageSettingsView(currentURL: tab.url)
                case "search": SearchEngineSettingsView()
                default: AboutTiptoeView(version: "0.1.0 (1)")
                }
            }
        }
        #endif
        .sheet(item: $libraryRequest) { section in
            LibraryView(initialSection: section) { url in tab.load(url) }
        }
    }

    /// 읽기 모드: 본문을 뽑아 전체 화면으로. 기사로 보기 어려운 페이지면 알림만.
    private func openReader() {
        isEditingAddress = false
        let source = tab
        let sourceURL = tab.url
        Task {
            // 뽑는 동안 다른 탭으로 바꾸거나 다른 페이지로 갔으면 버린다(캡처한 tab이 아니라 지금 고른 탭과 비교, 12/17 리뷰).
            let article = await source.extractArticle()
            guard store.selectedTab === source, source.url == sourceURL else { return }
            if let article {
                readerArticle = article
            } else {
                store.offerNotice("이 페이지는 읽기 모드로 볼 수 없어요")
            }
        }
    }

    /// 바 옆에 뜨는 확인 카드들 (앱 이동, HTTPS 실패).
    @ViewBuilder
    private var cards: some View {
        let edge: Edge = barPosition == .bottom ? .bottom : .top
        if tab.isPicking {
            ElementPickerPanel(tab: tab).transition(.move(edge: edge).combined(with: .opacity))
        } else if store.undoOffer != nil {
            UndoToast(store: store).transition(.move(edge: edge).combined(with: .opacity))
        } else if tab.httpsFailedURL != nil {
            HTTPSFallbackCard(tab: tab).transition(.move(edge: edge).combined(with: .opacity))
        } else if tab.pendingAppURL != nil {
            AppOpenCard(tab: tab).transition(.move(edge: edge).combined(with: .opacity))
        } else if let count = store.staleSuggestion, !tab.isPrivate, !isEditingAddress {
            StaleTabsCard(store: store, count: count).transition(.move(edge: edge).combined(with: .opacity))
        }
    }

    /// 큰 바와 알약을 둘 다 항상 붙여 두고 투명도·크기만 바꾼다.
    /// 스크롤 도중에 뷰를 떼고 붙이면 진행 중인 터치가 사라진 뷰를 가리켜 UIKit이 크래시한다.
    private var bar: some View {
        let collapsed = barHidesSpace
        let anchor: UnitPoint = barPosition == .bottom ? .bottom : .top
        let compact = barScroll == .compact
        // 스크롤로 내려가는 동안: 바를 숨기거나(기본) 사이트 주소만 작게 남긴다(설정). 위로 스크롤하면 다시 나온다.
        // 둘 다 항상 붙여 두고 투명도만 바꾼다(터치 중 뷰 제거 크래시 방지).
        return ZStack(alignment: barPosition == .bottom ? .bottom : .top) {
            fullBar
                .opacity(collapsed ? 0 : 1)
                .offset(y: collapsed && !compact ? (barPosition == .bottom ? 90 : -90) : 0)
                .scaleEffect(collapsed ? (compact ? 0.9 : 0.96) : 1, anchor: anchor)
                .allowsHitTesting(!collapsed)
                .accessibilityHidden(collapsed)
            compactPill
                .opacity(collapsed && compact ? 1 : 0)
                .scaleEffect(collapsed && compact ? 1 : 1.15, anchor: anchor)
                .allowsHitTesting(collapsed && compact)
                .accessibilityHidden(!(collapsed && compact))
        }
        .animation(.snappy(duration: 0.28), value: collapsed)
    }

    static let pillHeight: CGFloat = 34

    /// 스크롤 중 작은 주소: 누르면 바가 다시 펼쳐진다.
    private var compactPill: some View {
        Button {
            tab.isBarCollapsed = false
        } label: {
            HStack(spacing: 6) {
                if tab.url?.scheme == "https" {
                    Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Text(tab.url?.displayHost ?? "")
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: Self.pillHeight)
            .tiptoeGlass(in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("주소창 펼치기, \(tab.url?.displayHost ?? "")")
    }

    private var tabCount: Int { store.tabs(isPrivate: tab.isPrivate).count }

    /// 유리판 하나 안에 주소창 + 아이콘 3개를 한 줄로. 입력 중에는 주소창 + 취소.
    private var fullBar: some View {
        HStack(spacing: 2) {
            addressField
                .padding(.trailing, 3)

            if isEditingAddress {
                Button("취소") { isEditingAddress = false }
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: 46)
            } else {
                Button("새 탭", systemImage: "plus") {
                    store.newTab(groupID: tab.groupID, isPrivate: tab.isPrivate)
                }
                .buttonStyle(BarIconButtonStyle())

                Button(action: onShowTabs) {
                    Text("\(min(tabCount, 99))")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 21, height: 21)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(lineWidth: 1.7))
                        .foregroundStyle(tab.isPrivate ? Color.tiptoeAccent : .primary)
                }
                .accessibilityLabel(tab.isPrivate ? "시크릿 탭 \(tabCount)개 열림" : "탭 \(tabCount)개 열림")
                .buttonStyle(BarIconButtonStyle())

                Button("메뉴", systemImage: "line.3.horizontal") { isShowingMenu = true }
                    .buttonStyle(BarIconButtonStyle())
            }
        }
        .labelStyle(.iconOnly)
        .padding(7)
        .tiptoeGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .offset(x: swipeOffset)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        // 바를 좌우로 밀어 옆 탭으로. 탭 전환은 손을 뗀 뒤(onEnded)에만 한다 — 터치 중 화면 교체 크래시 방지.
        .simultaneousGesture(tabSwipe)
        .onChange(of: isSwipingBar) { _, swiping in
            // 제스처가 취소돼 onEnded가 오지 않아도 바가 옆으로 밀린 채 멈추지 않게.
            if !swiping, swipeOffset != 0 { withAnimation(.snappy(duration: 0.25)) { swipeOffset = 0 } }
        }
    }

    private var tabSwipe: some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($isSwipingBar) { _, swiping, _ in swiping = true }
            .onChanged { value in
                guard !isEditingAddress else { return }
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) * 1.4 else { return }
                let hasTarget = store.adjacentTab(to: tab, offset: dx < 0 ? 1 : -1) != nil
                // 넘어갈 탭이 없으면 덜 따라온다(고무줄).
                swipeOffset = hasTarget ? max(-70, min(70, dx * 0.5)) : max(-24, min(24, dx * 0.15))
            }
            .onEnded { value in
                let dx = value.translation.width
                let horizontal = abs(dx) > abs(value.translation.height) * 1.4
                withAnimation(.snappy(duration: 0.25)) { swipeOffset = 0 }
                guard !isEditingAddress, horizontal, abs(dx) > 60 || abs(value.predictedEndTranslation.width) > 140,
                      let target = store.adjacentTab(to: tab, offset: dx < 0 ? 1 : -1) else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                store.select(target)
            }
    }

    /// 주소창. 로딩·막은 수처럼 스크롤 중에도 바뀌는 부분은 뷰를 떼고 붙이지 않고 보이기만 바꾼다.
    private var addressField: some View {
        let showsSearchIcon = isEditingAddress || tab.url == nil
        let showsClear = isEditingAddress && !addressText.isEmpty
        let showsStop = !isEditingAddress && tab.isLoading
        let showsShield = !isEditingAddress && !tab.isLoading && tab.url != nil
        let showsHTTPWarning = showsShield && tab.url?.scheme == "http"
        let showsPiP = !isEditingAddress && tab.url != nil && tab.hasPlayingVideo

        return HStack(spacing: 9) {
            ZStack {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .opacity(showsSearchIcon ? 1 : 0)
                FaviconView(image: tab.favicon, host: tab.url?.host(), size: 22)
                    .opacity(showsSearchIcon ? 0 : 1)
            }
            .frame(width: 22, height: 22)

            TextField(tab.isPrivate ? "시크릿 검색 또는 주소" : "검색어 또는 주소", text: $addressText)
                .focused($isEditingAddress)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submitAddress)
                // 입력 중이 아닐 때: 누르면 입력 시작, 길게 누르면 지금 주소를 바로 복사(복사 메뉴 없이, 12/14 사용자 요청).
                // 글자 칸이 길게 누르기를 먼저 가져가지 않게 투명 막을 덮는다(입력 중에는 막을 치워 커서·선택을 그대로).
                .overlay {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            LongPressGesture(minimumDuration: 0.45)
                                .onEnded { _ in copyAddress() }
                                .exclusively(before: TapGesture().onEnded { isEditingAddress = true })
                        )
                        .allowsHitTesting(!isEditingAddress)
                }

            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .opacity(showsHTTPWarning ? 1 : 0)
                .frame(width: showsHTTPWarning ? nil : 0)
                .accessibilityLabel("보안 연결 아님")
                .accessibilityHidden(!showsHTTPWarning)

            // 영상이 재생 중일 때만: 누르면 PiP(작은 화면)로. 뷰는 항상 붙여 두고 폭·투명도만 바꾼다.
            Button {
                Task {
                    let result = await BackgroundPlayback.shared.enterPictureInPicture(tab)
                    if result != "ok" { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
                }
            } label: {
                Image(systemName: "pip.enter")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.tiptoeAccent)
                    .frame(width: 34, height: 34)
                    .background(Color(.systemBackground).opacity(0.85), in: Circle())
            }
            .buttonStyle(.plain)
            .opacity(showsPiP ? 1 : 0)
            .frame(width: showsPiP ? 34 : 0)
            .allowsHitTesting(showsPiP)
            .accessibilityLabel("PiP로 보기")
            .accessibilityHidden(!showsPiP)
            .animation(.snappy(duration: 0.2), value: showsPiP)

            ZStack(alignment: .trailing) {
                Button("지우기", systemImage: "xmark.circle.fill") { addressText = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tertiary)
                    .frame(width: 34, height: 34)
                    .opacity(showsClear ? 1 : 0)
                    .allowsHitTesting(showsClear)
                    .accessibilityHidden(!showsClear)
                Button("중지", systemImage: "xmark", action: tab.stopLoading)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .opacity(showsStop ? 1 : 0)
                    .allowsHitTesting(showsStop)
                    .accessibilityHidden(!showsStop)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .frame(height: 46)
        .background(Color(.tertiarySystemFill), in: Capsule())
        // 둥근 주소칸 어디를 눌러도 입력을 시작한다. 예전엔 글자 칸만 반응해서 아이콘·여백·숨은 버튼 자리를 누르면
        // 아무 일도 없었다(12/9 사용자). 안의 PiP·중지·지우기 버튼은 보일 때 버튼이 먼저 받는다.
        .contentShape(Capsule())
        // 캡슐의 아이콘·여백도 글자 칸과 같게: 누르면 입력, 길게 누르면 주소 복사(안의 PiP·중지·지우기 버튼이 먼저 받는다).
        .gesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in if !isEditingAddress { copyAddress() } }
                .exclusively(before: TapGesture().onEnded { if !isEditingAddress { isEditingAddress = true } })
        )
        // 불러오는 동안 주소 칸 아래쪽에 진행 막대 (항상 붙여 두고 투명도로만 보인다).
        .overlay(alignment: .bottomLeading) {
            LoadProgressBar(tab: tab, isHidden: isEditingAddress)
        }
    }

    /// 지금 주소를 클립보드에 복사하고 알림을 띄운다. 추적 파라미터를 뺀 주소(공유·주소 편집과 같게).
    private func copyAddress() {
        guard let url = tab.url, url.scheme == "http" || url.scheme == "https" else { return }
        let clean = TrackingParameters.shareable(url)
        UIPasteboard.general.url = clean
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        store.offerNotice("주소를 복사했어요")
    }

    private func submitAddress() {
        guard let url = AddressResolver.resolve(addressText) else { return }
        tab.load(url)
        isEditingAddress = false
    }
}

#Preview {
    BrowserView(store: TabStore())
}

#if DEBUG
struct DebugPage: Identifiable {
    let id: String
}
#endif

/// 주소 칸 아래 진행 막대. 진행률은 불러오는 동안 수십 번 바뀌므로 따로 떼어 이 뷰만 다시 그린다.
private struct LoadProgressBar: View {
    let tab: BrowserTab
    let isHidden: Bool

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.tiptoeAccent)
                .frame(width: max(8, proxy.size.width * tab.loadProgress), height: 2.5)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(.easeOut(duration: 0.2), value: tab.loadProgress)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 1)
        .opacity(tab.isLoading && !isHidden ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: tab.isLoading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
