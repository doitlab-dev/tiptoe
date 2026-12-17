import Foundation
import Observation
import UIKit
import WebKit

/// 탭 하나. WKWebView를 소유하고, 화면에 필요한 상태(주소·제목·이동 가능 여부)를 노출한다.
@MainActor
@Observable
final class BrowserTab: NSObject, Identifiable {
    let id: UUID
    let isPrivate: Bool
    /// 웹뷰는 처음 쓸 때 만든다(복원한 탭은 선택될 때). 탭이 수십 개여도 앱을 켤 때 웹뷰를 한꺼번에 만들지 않고,
    /// 창이 생기기 전에 만들어지는 일도 없다(CLAUDE.md 첫 터치 크래시).
    @ObservationIgnored private(set) lazy var webView: WKWebView = makeWebView()
    /// 웹뷰를 만들었는지. 안 만든 탭은 닫거나 저장할 때 웹뷰를 새로 만들지 않는다.
    @ObservationIgnored private(set) var hasWebView = false
    /// 페이지가 연 새 창일 때 WebKit이 넘겨준 설정 (웹뷰를 만들 때 그대로 쓴다).
    @ObservationIgnored private var givenConfiguration: WKWebViewConfiguration?

    /// 속한 그룹. nil이면 "그룹 없음".
    var groupID: UUID?
    /// 마지막으로 본 시각 (오래 안 본 탭 정리용).
    var lastActiveAt = Date()
    /// 고정한 탭: 맨 앞에 두고, 닫기 버튼·밀어서 닫기·정리 대상에서 빠진다.
    var isPinned = false
    /// 카드형 탭 화면에 쓰는 미리보기.
    private(set) var snapshot: UIImage?

    private(set) var url: URL?
    private(set) var title: String = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    /// 페이지 불러오기 진행률(0~1). 주소창 아래 진행 막대용.
    private(set) var loadProgress: Double = 0
    private(set) var favicon: UIImage?
    /// 페이지 바탕색. 상태바·바 뒤 영역에 쓴다. (theme-color는 어두운 경우가 있어 상태바 글자가 안 보여 쓰지 않는다.)
    private(set) var pageColor: UIColor?
    /// 페이지 위·아래 끝에 고정 메뉴가 있음 → 그쪽 바 뒤로 페이지를 깔지 않는다.
    var hasFixedTopBar = false
    var hasFixedBottomBar = false
    /// 마지막으로 누른 링크·버튼 주변 글자 (다운로드 파일 이름 힌트, `DownloadNameHints`).
    @ObservationIgnored var lastClickTexts: (texts: [String], at: Date)?
    /// 이 탭을 새 창으로 연 탭 (Gmail 첨부파일처럼 새 창에서 내려받을 때 연 탭의 힌트를 쓴다).
    @ObservationIgnored weak var openerTab: BrowserTab?
    /// 사람이 메인 프레임을 마지막으로 누른 시각(`DownloadNameHints`). 누른 뒤 스크립트가 이어 가는 앱 전환(인증 요청 → 앱)을
    /// 허용하는 데만 쓰고, 한 번 쓰면 지운다(한 번 누름으로 앱 하나만).
    @ObservationIgnored var lastUserTapAt: Date?
    /// 페이지가 연 새 창일 때, 창을 연 순간의 부모 탭 누름 시각. 첫 이동에 한 번만 쓴다(부모의 나중 누름을 빌리지 않게).
    @ObservationIgnored var inheritedTapAt: Date?
    /// 주소창 등으로 누름 기록을 지운 횟수. 앱 열기를 기다리는 사이 지웠으면 되돌리지 않는다.
    @ObservationIgnored private var tapResetCount = 0

    /// 방금(3초 안) 사람이 누른 동작에서 시작된 이동인지. 쓰면 지운다.
    fileprivate func consumeRecentTap() -> Bool {
        let at = lastUserTapAt ?? inheritedTapAt
        guard let at, Date().timeIntervalSince(at) < 3 else { return false }
        lastUserTapAt = nil
        inheritedTapAt = nil
        return true
    }

    fileprivate func hasRecentTap() -> Bool {
        guard let at = lastUserTapAt ?? inheritedTapAt else { return false }
        return Date().timeIntervalSince(at) < 3
    }
    /// 스크롤 중에 들어온 고정 메뉴 상태. 스크롤이 끝나면 적용한다.
    @ObservationIgnored private var pendingFixedBars: (top: Bool, bottom: Bool)?

    /// 고정 메뉴 상태가 바뀌면 웹페이지 영역 크기가 바뀐다. 손가락이 닿아 있거나 미끄러지는 중에 크기를 바꾸면
    /// WebKit이 스크롤을 놓치고 손을 뗄 때 탭으로 처리해 링크가 열린다(11/30 실기기, Gmail 목록). 그래서 스크롤이 끝난 뒤에 적용한다.
    func updateFixedBars(top: Bool, bottom: Bool) {
        let scrollView = webView.scrollView
        if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating || isUserScrolling {
            pendingFixedBars = (top, bottom)
            return
        }
        pendingFixedBars = nil
        if hasFixedTopBar != top { hasFixedTopBar = top }
        if hasFixedBottomBar != bottom { hasFixedBottomBar = bottom }
    }

    private func applyPendingFixedBars() {
        guard let pending = pendingFixedBars else { return }
        updateFixedBars(top: pending.top, bottom: pending.bottom)
    }
    /// 소리 나는 영상이 재생 중 (주소창 PiP 버튼).
    var hasPlayingVideo = false
    /// 손가락으로 끌거나 미끄러지는 중. 이 동안에는 웹페이지 크기를 바꾸지 않는다(`BrowserView.layoutHidesSpace`).
    private(set) var isUserScrolling = false
    /// 아래로 스크롤 중이면 true → 하단 바를 작게 줄인다.
    var isBarCollapsed = false {
        didSet { if oldValue != isBarCollapsed { lastBarToggle = Date() } }
    }
    /// 이 페이지에서 막은 항목 수 (콘텐츠 차단 연결 전까지는 0).
    private(set) var blockedCount = 0
    /// 페이지가 다른 앱을 열려고 할 때 확인을 기다리는 주소.
    var pendingAppURL: URL?
    /// 앱 열기를 요청한 사이트 (카드가 떠 있는 동안 페이지가 바뀌어도 이 사이트만 허용 목록에 넣는다).
    @ObservationIgnored private(set) var pendingAppOrigin: String?
    @ObservationIgnored private var pendingAppSourceIsMainFrame = true
    /// 스크립트가 새 창을 연 시각들(최근 10초, 탭 폭탄 방지).
    @ObservationIgnored fileprivate var scriptWindowTimes: [Date] = []
    /// 데스크톱 사이트 요청 여부.
    private(set) var requestsDesktopSite = false
    /// 요소 숨기기 모드: nil이면 꺼짐. 켜져 있고 selection이 nil이면 아직 고르지 않음.
    private(set) var isPicking = false
    private(set) var pickSelection: ElementPicker.Selection?
    /// HTTPS로 바꿔 열었다가 실패했을 때, 원래 http 주소 (확인 카드 표시용).
    var httpsFailedURL: URL?
    /// 이번 이동에서 https로 바꾼 원래 http 주소.
    @ObservationIgnored private var upgradedFromHTTP: URL?

    /// 페이지가 새 창(target=_blank, window.open)을 열려 할 때 호출. 새 탭의 웹뷰를 돌려준다.
    @ObservationIgnored
    var onRequestNewTab: ((_ configuration: WKWebViewConfiguration, _ opener: BrowserTab) -> WKWebView?)?
    /// 페이지가 window.close()를 불렀을 때 (페이지가 연 새 창만 닫는다).
    @ObservationIgnored var onRequestClose: ((BrowserTab) -> Void)?
    /// 링크 길게 누르기 메뉴: 뒤에서 새 탭으로 열기(`inPrivate` = 시크릿 탭으로).
    @ObservationIgnored var onOpenLinkInBackground: ((_ url: URL, _ inPrivate: Bool) -> Void)?
    /// 페이지 스크립트가 연 새 창인지 (window.close()는 이런 창만 닫을 수 있다).
    @ObservationIgnored var wasOpenedByPage = false
    /// 페이지를 한 번이라도 띄웠는지 (새 창이 바로 다운로드로 바뀐 빈 탭인지 판단).
    @ObservationIgnored private var hasCommitted = false
    /// 새 창이 페이지를 띄우기 전에 다운로드로 바뀌었다(탭 화면으로 넘어가지 않고, 다 받으면 닫는다).
    @ObservationIgnored private(set) var becameDownload = false

    /// 주소·제목·그룹 등 저장할 값이 바뀌었을 때 (TabStore가 저장을 예약).
    @ObservationIgnored
    var onStateChange: (() -> Void)?
    /// 이동할 때마다 올라가는 번호. 저장할 때 바뀐 탭만 뒤로/앞으로 기록(interactionState)을 다시 읽는다.
    @ObservationIgnored private(set) var stateRevision = 0

    private func markStateChanged() {
        stateRevision += 1
        onStateChange?()
    }

    @ObservationIgnored
    private var lastScrollOffset: CGFloat = 0
    /// 바를 숨기거나 펼친 마지막 시각 (레이아웃 변화로 바가 계속 접혔다 펴지는 것 방지).
    @ObservationIgnored
    private var lastBarToggle = Date.distantPast
    /// 안쪽 영역 스크롤이 멈추기를 기다리는 중 (`innerScrolled`).
    @ObservationIgnored private var innerScrollEnd: Task<Void, Never>?
    /// 마지막으로 commit한 페이지의 호스트(사이트가 바뀌었는지 볼 때).
    @ObservationIgnored private var lastCommittedHost: String?
    #if DEBUG
    @ObservationIgnored private var debugPulled = false
    #endif
    /// SPA(history.pushState) 이동은 내비게이션 콜백이 오지 않으므로 웹뷰 속성을 직접 지켜본다.
    @ObservationIgnored
    private var observations: [NSKeyValueObservation] = []

    /// 복원된 탭이 아직 웹뷰에 불러오지 않은 상태 (선택될 때 불러온다).
    @ObservationIgnored
    private var pendingRestore: (state: Data?, url: URL?)?

    /// - Parameters:
    ///   - isPrivate: true면 디스크에 아무것도 남기지 않는 별도 저장소를 쓴다(시크릿 탭).
    ///   - configuration: 페이지가 연 새 창일 때 WebKit이 넘겨준 설정. 반드시 그대로 써야 한다.
    init(id: UUID = UUID(), isPrivate: Bool = false, groupID: UUID? = nil, configuration: WKWebViewConfiguration? = nil) {
        self.id = id
        self.isPrivate = isPrivate
        self.groupID = groupID
        self.givenConfiguration = configuration
        super.init()
    }

    /// 웹뷰를 만든 탭들 (설정을 열린 탭에 바로 반영할 때).
    private static let liveTabs = NSHashTable<BrowserTab>.weakObjects()

    /// 설정 > 안전한 브라우징을 바꾸면 열린 탭에도 바로 반영한다(예전엔 새로 연 탭부터 적용).
    static func applySafeBrowsingToOpenTabs() {
        let on = SettingsKey.bool(SettingsKey.safeBrowsing)
        for tab in liveTabs.allObjects where !tab.isShutDown {
            tab.webView.configuration.preferences.isFraudulentWebsiteWarningEnabled = on
        }
    }

    private func makeWebView() -> WKWebView {
        hasWebView = true
        Self.liveTabs.add(self)
        let resolved: WKWebViewConfiguration
        if let given = givenConfiguration {
            // 페이지가 연 새 창: WebKit이 준 설정을 그대로 써야 하지만, 스크립트·차단 규칙을 담는 컨트롤러는
            // 부모 탭과 공유하면 한쪽의 사이트별 예외가 다른 쪽을 덮어쓰므로 새로 만든다.
            given.userContentController = WKUserContentController()
            Self.installScripts(in: given.userContentController)
            // 부모에서 물려받은 설정이라도 보안 설정은 다시 정한다(L20). 저장소(일반/시크릿)는 WebKit이 부모 것을 그대로 준다.
            given.preferences.isFraudulentWebsiteWarningEnabled = SettingsKey.bool(SettingsKey.safeBrowsing)
            given.preferences.javaScriptCanOpenWindowsAutomatically = false
            resolved = given
            // 부모가 그룹 격리 저장소를 쓰면 새 창도 같은 저장소다(WebKit이 준 설정 그대로).
            activeStoreID = given.websiteDataStore.identifier
        } else {
            let storeID = isPrivate ? nil : Self.isolatedStoreResolver?(groupID)
            activeStoreID = storeID
            resolved = Self.makeConfiguration(isPrivate: isPrivate, storeID: storeID)
        }
        givenConfiguration = nil
        let wv = WKWebView(frame: .zero, configuration: resolved)
        wv.allowsBackForwardNavigationGestures = true
        // 화면 끝을 밀어 뒤로·앞으로 가면 WebKit이 이전 화면 사진을 먼저 보여 주는 동안 원래 페이지의 영상 소리가 이어졌다
        // (12/14 사용자 보고: 쇼츠에서 밀어서 뒤로 가면 소리가 늦게 꺼짐). 실제로 다른 기록으로 넘어갔으면 소리 나는 영상을 멈춘다.
        for recognizer in wv.gestureRecognizers ?? [] where recognizer is UIScreenEdgePanGestureRecognizer {
            recognizer.addTarget(self, action: #selector(navigationSwipeChanged(_:)))
        }
        #if DEBUG
        NSLog("[Swipe] edge recognizers=%d", (wv.gestureRecognizers ?? []).filter { $0 is UIScreenEdgePanGestureRecognizer }.count)
        #endif
        wv.isFindInteractionEnabled = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.scrollView.delegate = self
        installPullToRefresh(on: wv)
        ContentBlocker.shared.register(wv.configuration.userContentController, isPrivate: isPrivate)
        BlockCounter.shared.register(wv, tab: self)
        ElementPicker.shared.register(wv, tab: self)
        observations = [
            wv.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            wv.observe(\.estimatedProgress) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.loadProgress = webView.estimatedProgress }
            },
            wv.observe(\.isLoading) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            },
            wv.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            wv.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            wv.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            // 페이지 바탕색이 바뀌면(다크 모드 전환 등) 상태바 뒤 색도 따라간다. 다 불러올 때 한 번만 읽으면
            // 시크릿 탭(어두운 화면)에서 다크 모드를 따르는 페이지의 상태바 뒤가 흰색으로 남았다(12/3).
            wv.observe(\.underPageBackgroundColor) { [weak self] _, _ in
                MainActor.assumeIsolated { if self?.pageColor != nil { self?.updatePageColor() } }
            },
        ]
        MediaWatcher.shared.register(wv, tab: self)
        DownloadNameHints.shared.register(wv, tab: self)
        PageLayoutWatcher.shared.register(wv, tab: self)
        PageDarkMode.shared.register(wv, tab: self)
        #if DEBUG
        let hasWindow = UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow != nil }
        NSLog("[BrowserTab] web view created, key window exists: %@", hasWindow ? "yes" : "NO")
        #endif
        return wv
    }

    /// 일반 탭은 기본 저장소를 공유하고, 시크릿 탭은 시크릿 세션마다 새 비영구 저장소를 쓴다.
    private static var privateDataStore = WKWebsiteDataStore.nonPersistent()

    /// 마지막 시크릿 탭을 닫았을 때: 다음 시크릿 세션은 새 저장소를 쓰게 바로 바꾸고,
    /// 이전 저장소의 쿠키·캐시·사이트 데이터를 지운다(지우는 도중에 새 시크릿 탭이 열려도 섞이지 않게).
    /// 시크릿에서 바꾼 사이트 설정·숨긴 요소·파비콘도 함께 버린다.
    /// 시크릿 탭에서 "이 사이트는 항상 허용"한 호스트 (기기에 남기지 않고 세션이 끝나면 버린다).
    private static var privateAppOpenHosts: Set<String> = []

    /// "다시 묻지 않기"는 사이트 + 앱 스킴 단위로 기억한다(12/10 보안 리포트 H4: 한 번 허용한 사이트가
    /// 다른 앱 스킴(결제·전화 등)까지 묻지 않고 여는 일이 없게). 예전 형식(호스트만)은 쓰지 않는다.
    private static func appOpenKey(host: String, scheme: String) -> String { host.lowercased() + "|" + scheme.lowercased() }

    private static func allowAppOpen(for host: String, scheme: String, isPrivate: Bool) {
        let key = appOpenKey(host: host, scheme: scheme)
        if isPrivate {
            privateAppOpenHosts.insert(key)
            return
        }
        var keys = (UserDefaults.standard.stringArray(forKey: SettingsKey.appOpenAllowedHosts) ?? []).filter { $0.contains("|") }
        if !keys.contains(key) { keys.append(key) }
        UserDefaults.standard.set(keys, forKey: SettingsKey.appOpenAllowedHosts)
    }

    private static func isAppOpenAllowed(for host: String?, scheme: String, isPrivate: Bool) -> Bool {
        guard let host, !host.isEmpty else { return false }
        let key = appOpenKey(host: host, scheme: scheme)
        if isPrivate, privateAppOpenHosts.contains(key) { return true }
        return (UserDefaults.standard.stringArray(forKey: SettingsKey.appOpenAllowedHosts) ?? []).contains(key)
    }

    /// 시크릿 탭 미리보기 그림을 버린다(앱을 내릴 때).
    func forgetSnapshot() {
        if isPrivate { snapshot = nil }
    }

    /// 흔적 지우기(탭 유지)·데이터 관리 모두 지우기: 열린 시크릿 탭은 그대로 두고 시크릿 저장소의 데이터와 세션 기억만 지운다.
    static func clearPrivateSessionData() async {
        privateAppOpenHosts.removeAll()
        HTTPSUpgrade.clearPrivateSession()
        FaviconLoader.shared.clearPrivateSession()
        SiteSettings.shared.clearPrivateSession()
        HiddenElements.shared.clearPrivateSession()
        await privateDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    static func endPrivateSession() {
        let old = privateDataStore
        privateDataStore = .nonPersistent()
        privateAppOpenHosts.removeAll()
        HTTPSUpgrade.clearPrivateSession()
        SiteSettings.shared.clearPrivateSession()
        HiddenElements.shared.clearPrivateSession()
        FaviconLoader.shared.clearPrivateSession()
        OpenedFiles.removePrivate()
        Task { await old.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }
    }

    /// 그룹 id → 그 그룹이 쓸 격리 저장소 식별자(없으면 기본 저장소). TabStore가 정해 둔다.
    @ObservationIgnored static var isolatedStoreResolver: ((UUID?) -> UUID?)?
    /// 이 탭의 웹뷰가 쓰는 격리 저장소 식별자(nil = 기본·시크릿). 웹뷰를 만들 때 정해진다.
    @ObservationIgnored private(set) var activeStoreID: UUID?

    static func makeConfiguration(isPrivate: Bool, storeID: UUID? = nil) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? privateDataStore : storeID.map(IsolatedStores.store(for:)) ?? .default()
        configuration.preferences.isFraudulentWebsiteWarningEnabled = SettingsKey.bool(SettingsKey.safeBrowsing)
        // 의도를 분명히: JavaScript는 켜고(사이트별 끄기는 이동할 때 정한다), 사용자 동작 없는 팝업은 막는다(L23).
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.upgradeKnownHostsToHTTPS = SettingsKey.bool(SettingsKey.httpsOnly)
        // 영상은 화면 안에서 재생하고, 사용자가 누르기 전에는 자동 재생하지 않는다.
        // (인라인 재생이 꺼져 있으면 유튜브 피드 미리보기가 전체 화면으로 튀어나온다.)
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.applicationNameForUserAgent = Self.safariApplicationName
        #if DEBUG
        // 시뮬레이터 백그라운드 재생 시험용: 누르지 않아도 자동 재생
        if ProcessInfo.processInfo.arguments.contains("-mediaTest") { configuration.mediaTypesRequiringUserActionForPlayback = [] }
        #endif
        installScripts(in: configuration.userContentController)
        return configuration
    }

    /// 탭마다 붙이는 페이지 스크립트와 메시지 핸들러.
    private static func installScripts(in controller: WKUserContentController) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-noScripts") { return }
        #endif
        BlockCounter.install(in: controller)
        ElementPicker.install(in: controller)
        MediaWatcher.install(in: controller)
        DownloadNameHints.install(in: controller)
        PageLayoutWatcher.install(in: controller)
        PageDarkMode.install(in: controller)
        if SettingsKey.bool(SettingsKey.backgroundPlayback) {
            controller.addUserScript(backgroundPlaybackScript)
        }
        if SettingsKey.bool(SettingsKey.stripTrackingParameters) {
            controller.addUserScript(LinkUnwrapper.canonicalScript)
        }
    }

    /// 백그라운드 재생: 페이지에는 항상 "화면에 보이는 중"으로 알린다.
    /// 유튜브 등은 앱이 내려가면(visibilitychange) 영상을 멈추기 때문. 소리 자체는 Info.plist의 audio 백그라운드 모드로 유지된다.
    private static let backgroundPlaybackScript = WKUserScript(source: """
    (() => {
      try {
        Object.defineProperty(Document.prototype, 'hidden', { get: () => false, configurable: true });
        Object.defineProperty(Document.prototype, 'visibilityState', { get: () => 'visible', configurable: true });
        Object.defineProperty(Document.prototype, 'webkitVisibilityState', { get: () => 'visible', configurable: true });
        Object.defineProperty(Document.prototype, 'webkitHidden', { get: () => false, configurable: true });
      } catch (e) {}
      const stop = (e) => e.stopImmediatePropagation();
      for (const type of ['visibilitychange', 'webkitvisibilitychange']) {
        window.addEventListener(type, stop, true);
        document.addEventListener(type, stop, true);
      }
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    /// 카드형 미리보기를 갱신한다. 탭 화면을 열기 직전에 현재 탭에서 호출.
    /// 화면에 보이는 탭만 찍을 수 있다(창에 없는 웹뷰는 빈 그림이 나온다).
    func captureSnapshot() async {
        guard hasWebView, webView.window != nil, let capturedURL = url, !isShutDown, !webView.isLoading else { return }
        let generation = navigationGeneration
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 300
        // 찍는 사이에 탭이 닫히거나 다른 페이지로 갔으면 버린다(반쯤 그려진 다음 페이지가 저장되지 않게).
        guard let image = try? await webView.takeSnapshot(configuration: config),
              !Task.isCancelled, !isShutDown, url == capturedURL, generation == navigationGeneration else { return }
        snapshot = image
        if !isPrivate { TabSnapshots.save(image, for: id) }
    }

    /// - Parameter exact: 다른 앱에서 넘어온 링크처럼 주소를 그대로 열어야 할 때 (추적 파라미터 제거·HTTPS 전환을 건너뜀).
    func load(_ url: URL, exact: Bool = false) {
        pendingRestore = nil
        upgradedFromHTTP = nil
        exactURL = exact ? url : nil
        // 주소창·북마크·홈페이지로 여는 주소는 페이지를 누른 것과 무관하다: 직전 누름으로 앱이 열리지 않게 지운다(1.0.5 리뷰).
        lastUserTapAt = nil
        inheritedTapAt = nil
        tapResetCount += 1
        // 다른 주소로 가면 이전 페이지의 확인 카드는 치운다.
        if pendingAppURL != nil { pendingAppURL = nil; pendingAppOrigin = nil }
        if httpsFailedURL != nil { httpsFailedURL = nil }
        if OpenedFiles.contains(url) {
            // 받은 문서: 그 문서가 든 폴더만 읽을 수 있게 연다.
            webView.loadFileURL(url, allowingReadAccessTo: OpenedFiles.readAccessFolder(for: url))
            return
        }
        webView.load(URLRequest(url: url))
    }

    /// 한 번만 그대로 열 주소 (기본 브라우저로 받은 링크).
    @ObservationIgnored private var exactURL: URL?

    // MARK: - 저장·복원

    /// 저장된 탭을 되살린다. 웹뷰에는 아직 불러오지 않고 주소·제목만 보여준다.
    static func restored(
        id: UUID, url: URL?, title: String, groupID: UUID?, lastActiveAt: Date, interactionState: Data?
    ) -> BrowserTab {
        let tab = BrowserTab(id: id, groupID: groupID)
        tab.url = url
        tab.title = title
        tab.lastActiveAt = lastActiveAt
        tab.favicon = FaviconLoader.shared.cachedIcon(for: url)
        tab.snapshot = TabSnapshots.load(for: id)
        tab.pendingRestore = (interactionState, url)
        return tab
    }

    /// 선택될 때 호출: 아직 불러오지 않은 복원 탭이면 뒤로/앞으로 기록까지 되살린다.
    func activateIfNeeded() {
        guard let restore = pendingRestore else { return }
        pendingRestore = nil
        // 받은 문서는 뒤로/앞으로 기록으로 되살리면 읽기 허락이 없어 빈 화면이 된다: 파일을 다시 연다.
        if let url = restore.url, url.isFileURL {
            if FileManager.default.fileExists(atPath: url.path) { load(url) }
            return
        }
        if let state = restore.state {
            webView.interactionState = state
        } else if let url = restore.url {
            webView.load(URLRequest(url: url))
        }
    }

    /// 저장할 뒤로/앞으로 기록. 아직 불러오지 않은 탭은 이전에 저장한 값을 그대로 쓴다.
    var interactionStateData: Data? {
        if let pendingRestore { return pendingRestore.state }
        guard hasWebView else { return nil }
        return webView.interactionState as? Data
    }

    /// 콘텐츠 차단 규칙이 준비되기 전에 불러온 페이지인지 (준비되면 다시 불러온다).
    @ObservationIgnored private(set) var loadedBeforeBlockerReady = false
    #if DEBUG
    @ObservationIgnored var navStart: ContinuousClock.Instant?
    #endif

    /// 광고가 많은 페이지는 막은 요청마다 불린다(수십~수백 번). 관찰되는 값은 0.5초에 한 번만 바꾼다.
    @ObservationIgnored private var pendingBlocked = 0
    @ObservationIgnored private var blockedFlush: Task<Void, Never>?
    /// 페이지를 다 불러온 뒤 미리보기를 찍는 예약 (다음 이동·탭 닫기 때 취소).
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    /// 이동을 시작할 때마다 올라가는 번호 (미리보기를 찍는 사이 다른 이동이 시작됐는지 확인).
    @ObservationIgnored private var navigationGeneration = 0

    /// 이 페이지에서 막은 도메인과 횟수 (사이트 보호 화면에 보여 준다).
    private(set) var blockedDomains: [String: Int] = [:]
    @ObservationIgnored private var pendingDomains: [String: Int] = [:]

    func recordBlocked(host: String) {
        guard !isShutDown else { return }
        pendingBlocked += 1
        pendingDomains[host, default: 0] += 1
        guard blockedFlush == nil else { return }
        blockedFlush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            // 페이지가 바뀌거나 탭이 닫혀 취소됐으면 아무것도 하지 않는다(새 페이지의 예약을 지우지 않게).
            guard let self, !Task.isCancelled, !isShutDown else { return }
            let count = pendingBlocked
            pendingBlocked = 0
            blockedFlush = nil
            blockedCount += count
            blockedDomains.merge(pendingDomains, uniquingKeysWith: +)
            if !isPrivate { ProtectionStats.shared.record(count, domains: pendingDomains) }
            pendingDomains = [:]
        }
        #if DEBUG
        NSLog("[BlockCounter] %@ blocked: %d", url?.host() ?? "-", blockedCount)
        #endif
    }

    /// 광고 차단 규칙이 준비된 뒤, 규칙 없이 불러온 페이지를 다시 불러온다.
    func reloadIfLoadedBeforeBlocker() {
        guard loadedBeforeBlockerReady else { return }
        loadedBeforeBlockerReady = false
        if url != nil { webView.reload() }
    }

    // MARK: 뒤로·앞으로 갈 때 스크롤 위치
    // 저장본(뒤로 가기 캐시)이 없어 페이지를 다시 불러오면 WebKit은 떠날 때의 위치를 페이지가 다 그려지기 전에 적용한다.
    // 글 목록이 나중에 길어지는 사이트는 그 순간 페이지가 짧아 맨 아래에 붙은 채 남았다(12/17 사용자 보고: 이토렌드 잦음, 사커라인·클리앙 간혹).
    // 떠날 때 위치를 기억했다가, 다시 왔을 때 제자리가 아니면 페이지가 충분히 길어진 뒤 그 위치로 맞춘다.

    /// 기록 항목별로 떠날 때의 스크롤 위치. 키는 주소(WebKit의 기록 항목 객체는 읽을 때마다 달라질 수 있어 객체로는 못 찾는다).
    @ObservationIgnored private var leftScrollOffsets: [String: CGFloat] = [:]
    @ObservationIgnored private var isBackForwardLoad = false
    @ObservationIgnored private var scrollRestoreTask: Task<Void, Never>?
    /// 되살리는 사이 사용자가 직접 스크롤했으면 건드리지 않는다.
    @ObservationIgnored private var userScrolledDuringRestore = false
    @ObservationIgnored private var restoreStartedAt = Date.distantPast

    private func rememberScrollOffset() {
        guard hasWebView, let item = webView.backForwardList.currentItem else { return }
        storeScrollOffset(webView.scrollView.contentOffset.y, for: item.url.absoluteString)
    }

    /// 위치 기억(모든 경로가 여기로). 너무 많아지면 지금 뒤로·앞으로 기록에 있는 주소만 남긴다.
    private func storeScrollOffset(_ offset: CGFloat, for key: String, keepExistingIfNearTop: Bool = false) {
        // SPA가 화면을 바꾸며 먼저 맨 위로 올려 버린 뒤라면, 앞서 기억한 위치를 0으로 덮지 않는다.
        if keepExistingIfNearTop, offset < 50, (leftScrollOffsets[key] ?? 0) > offset { return }
        leftScrollOffsets[key] = offset
        if leftScrollOffsets.count > 200, hasWebView {
            let list = webView.backForwardList
            let live = Set((list.backList + list.forwardList + [list.currentItem].compactMap { $0 }).map(\.url.absoluteString))
            leftScrollOffsets = leftScrollOffsets.filter { live.contains($0.key) }
        }
    }

    private func startScrollRestoreIfNeeded() {
        spaBackURL = webView.backForwardList.backItem?.url.absoluteString
        scrollRestoreTask?.cancel()
        scrollRestoreTask = nil
        guard isBackForwardLoad else { return }
        isBackForwardLoad = false
        guard let item = webView.backForwardList.currentItem else { return }
        restoreScroll(for: item.url.absoluteString)
    }

    /// 주소만 바뀌는 이동(SPA). 글 목록 → 글 → 뒤로가 페이지를 다시 불러오지 않고 사이트가 목록을 다시 그리는 경우(이토렌드):
    /// 떠나는 화면의 위치를 기억하고, 바로 뒤 기록으로 돌아온 거면 목록이 다 그려진 뒤 그 위치로 맞춘다.
    @ObservationIgnored private var spaBackURL: String?

    private func handleSameDocumentNavigation(from oldURL: URL?) {
        guard hasWebView, let newURL = webView.url?.absoluteString else { return }
        if let oldURL {
            storeScrollOffset(webView.scrollView.contentOffset.y, for: oldURL.absoluteString, keepExistingIfNearTop: true)
        }
        let wentBack = newURL == spaBackURL
        spaBackURL = webView.backForwardList.backItem?.url.absoluteString
        scrollRestoreTask?.cancel()
        scrollRestoreTask = nil
        if wentBack { restoreScroll(for: newURL) }
    }

    private func restoreScroll(for key: String) {
        guard let target = leftScrollOffsets[key], target > 200 else {
            #if DEBUG
            NSLog("[ScrollRestore] no saved offset for %@", key)
            #endif
            return
        }
        userScrolledDuringRestore = false
        restoreStartedAt = Date()
        scrollRestoreTask = Task { @MainActor [weak self] in
            // 최대 10초 동안: 페이지가 길어지면 맞추고, 맞춘 뒤에도 사이트가 다시 그리며 밀어내면 다시 맞춘다.
            // 2초 동안 제자리가 유지되면 끝. 실기기에서 밀어서 뒤로 가기의 끝자락이 "직접 스크롤"로 잡혀
            // 바로 포기하던 것을 고침(12/17 사용자: 58에서 스크롤 위치만 안 됨).
            var steadyTicks = 0
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, self.hasWebView, !self.isShutDown else { return }
                if self.userScrolledDuringRestore { return }
                let sv = self.webView.scrollView
                // 아직 움직이는 중(밀기 끝자락·관성)이면 멈출 때까지 기다린다.
                if sv.isTracking || sv.isDragging || sv.isDecelerating { continue }
                if abs(sv.contentOffset.y - target) < 30 {
                    steadyTicks += 1
                    if steadyTicks >= 8 { return }
                    continue
                }
                steadyTicks = 0
                let maxY = sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom
                if maxY >= target {
                    sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: target), animated: false)
                    #if DEBUG
                    NSLog("[ScrollRestore] %@ → %.0f", self.url?.host() ?? "-", target)
                    #endif
                }
            }
        }
    }

    /// 밀어서 뒤로 가기를 시작할 때의 기록 위치. 손을 뗀 뒤 위치가 바뀌었으면(취소가 아니면) 영상을 멈춘다.
    @ObservationIgnored private var swipeStartItem: WKBackForwardListItem?
    /// 밀기 시작 때의 바로 뒤 기록과, 쇼츠라면 쇼츠에 들어오기 전 화면(밀어서 뒤로 가도 쇼츠를 건너뛰게).
    @ObservationIgnored private var swipeBackItem: WKBackForwardListItem?
    @ObservationIgnored private var swipeShortsExit: WKBackForwardListItem?

    @objc private func navigationSwipeChanged(_ recognizer: UIGestureRecognizer) {
        guard hasWebView else { return }
        switch recognizer.state {
        case .began:
            swipeStartItem = webView.backForwardList.currentItem
            swipeBackItem = webView.backForwardList.backItem
            swipeShortsExit = shortsExitItem()
        case .ended:
            let start = swipeStartItem
            let backItem = swipeBackItem
            let shortsExit = swipeShortsExit
            swipeStartItem = nil
            swipeBackItem = nil
            swipeShortsExit = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.hasWebView, !self.isShutDown, let start,
                      self.webView.backForwardList.currentItem !== start else { return }
                // 쇼츠에서 밀어서 뒤로 갔는데 직전 쇼츠로 왔으면, 쇼츠에 들어오기 전 화면까지 간다.
                if let shortsExit, let backItem, self.webView.backForwardList.currentItem === backItem, backItem !== shortsExit {
                    self.webView.go(to: shortsExit)
                }
                self.webView.evaluateJavaScript(
                    "document.querySelectorAll('video').forEach((v) => { if (!v.paused && !v.muted) v.pause(); });",
                    in: nil, in: BackgroundPlayback.world, completionHandler: nil)
            }
        case .cancelled, .failed:
            swipeStartItem = nil
            swipeBackItem = nil
            swipeShortsExit = nil
        default:
            break
        }
    }

    /// iOS 26+: WebKit 공개 API `obscuredContentInsets`(Safari와 같은 방식)를 쓴다.
    static var usesObscuredInsets: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// iOS 26+: 바가 덮는 영역을 WebKit에 알린다. 레이아웃 뷰포트가 그만큼 줄어 사이트의 고정·sticky 요소
    /// (하단 메뉴, 떠 있는 상담·위로가기 버튼, 100vh 전체 화면 페이지의 아래쪽)가 바 위에 그려지고,
    /// 스크롤되는 내용은 그대로 유리 바 뒤로 비친다. 고정 메뉴를 짐작해 웹뷰 크기를 바꾸던 방식(겹침·깜빡임)을 대신한다.
    func setObscuredInset(_ value: CGFloat, atTop: Bool) {
        guard #available(iOS 26.0, *) else { return }
        var inset = UIEdgeInsets.zero
        if atTop { inset.top = value } else { inset.bottom = value }
        obscuredInset = inset
        applyObscuredInset()
    }

    /// 로그인 저장소가 바뀌어 같은 탭을 새 웹뷰로 바꿀 때: 이전 웹뷰의 바 여백을 그대로 받는다.
    func adoptInsets(from other: BrowserTab) {
        if let inset = other.obscuredInset {
            obscuredInset = inset
            applyObscuredInset()
        }
        if other.hasWebView, other.webView.scrollView.contentInset != .zero {
            webView.scrollView.contentInset = other.webView.scrollView.contentInset
        }
    }

    /// iOS 26+: 페이지 맨 위에 보이는 색으로 페이지 바깥 바탕을 칠한다. 웹뷰가 상태바 밑까지 깔려 있어
    /// 맨 위에서는 상태바 뒤가 이 색으로 보인다(머리글이 흰색인데 페이지 바탕이 회색이면 띠가 생기던 것, 12/8).
    func setTopColor(_ color: UIColor) {
        rawTopColor = color
        guard Self.usesObscuredInsets, hasWebView else { return }
        let color = isDarkModeApplied ? color.invertedForDarkMode : color
        webView.underPageBackgroundColor = color
        // 상태바 뒤(웹뷰 밖)도 이 색으로. 로딩이 끝나기 전에도 바로 칠한다.
        pageColor = color
    }

    /// 마지막으로 정한 바 자리. 웹뷰가 화면에 붙기 전(크기 0)에 넣은 값은 적용되지 않아, 붙은 뒤·페이지를 열 때 다시 넣는다.
    @ObservationIgnored private var obscuredInset: UIEdgeInsets?

    func applyObscuredInset() {
        guard #available(iOS 26.0, *), let inset = obscuredInset, hasWebView else { return }
        let scrollView = webView.scrollView
        if scrollView.contentInset != .zero { scrollView.contentInset = .zero; scrollView.verticalScrollIndicatorInsets = .zero }
        guard let window = webView.window, webView.frame.height > 0 else { return }
        // 웹뷰는 화면 위아래 끝(상태바·홈 인디케이터)까지 깔려 있으므로 그 안전 영역도 덮인 곳에 넣는다.
        // 위쪽을 덮인 곳으로 알리면 WebKit이 사이트의 상단 고정 머리글 색을 상태바 뒤까지 늘려 그린다(Safari처럼).
        // 웹뷰가 실제로 안전 영역에 걸친 만큼만 더한다(키보드가 올라와 웹뷰가 키보드 위에서 끝나면 홈 인디케이터 몫은 없다).
        let frame = webView.convert(webView.bounds, to: window)
        let safe = window.safeAreaInsets
        var covered = inset
        covered.top += max(0, min(safe.top, safe.top - frame.minY))
        covered.bottom += max(0, min(safe.bottom, frame.maxY - (window.bounds.height - safe.bottom)))
        if webView.obscuredContentInsets == covered { return }
        // 맨 위에 있던 페이지는 위쪽 덮인 곳이 바뀐 뒤에도 맨 위에 둔다. 페이지를 연 뒤에 상태바 몫이 들어오면
        // 스크롤 위치가 그만큼 밀려, 유튜브 영상 화면에서 머리글이 잘리고 제목이 영상 밑에 가려졌다(12/14 사용자 보고, iPhone 13).
        let topChanged = webView.obscuredContentInsets.top != covered.top
        let topDelta = abs(webView.obscuredContentInsets.top - covered.top)
        let wasAtTop = abs(scrollView.contentOffset.y + scrollView.adjustedContentInset.top) <= 2 && !scrollView.isTracking
            && scrollView.refreshControl?.isRefreshing != true
        webView.obscuredContentInsets = covered
        if topChanged, wasAtTop {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.hasWebView, !self.isShutDown else { return }
                let sv = self.webView.scrollView
                let top = -sv.adjustedContentInset.top
                // 아래로 밀린 경우만(당겨서 새로고침·위쪽 튕김 중인 음수 쪽은 건드리지 않음).
                guard !sv.isTracking, !sv.isDragging, !sv.isDecelerating, sv.refreshControl?.isRefreshing != true,
                      sv.contentOffset.y > top + 1, sv.contentOffset.y <= top + topDelta + 2 else { return }
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: top), animated: false)
            }
        }
        #if DEBUG
        NSLog("[Obscured] %@ bottom=%.0f safe=%.0f frame=%.0f", url?.host() ?? "-", covered.bottom, window.safeAreaInsets.bottom, webView.frame.height)
        #endif
    }

    /// 유리 바가 덮는 만큼 페이지에 여백을 준다 (페이지 끝과 사이트의 고정 메뉴가 바 위에 오도록). iOS 26 미만.
    func setBarInset(_ value: CGFloat, atTop: Bool) {
        let scrollView = webView.scrollView
        var inset = UIEdgeInsets.zero
        if atTop { inset.top = value } else { inset.bottom = value }
        guard scrollView.contentInset != inset else { return }
        scrollView.contentInset = inset
        scrollView.verticalScrollIndicatorInsets = inset
    }

    /// 메인 프레임 이동 정책 호출 순번 (기다리는 동안 새 이동이 오면 이전 것은 버린다).
    @ObservationIgnored private var policyGeneration = 0
    /// 닫힌 탭 (실행 취소 대기 중). 이후 비동기 작업은 아무것도 하지 않는다.
    @ObservationIgnored private(set) var isShutDown = false

    /// 탭을 닫을 때: 소리·영상을 멈추고 페이지를 비운다.
    /// (실행 취소용으로 잠시 남아 있는 동안에도 재생되지 않도록. 되살릴 때는 저장해 둔 기록으로 새 탭을 만든다.)
    func shutDown() {
        isShutDown = true
        policyGeneration += 1
        snapshotTask?.cancel()
        blockedFlush?.cancel()
        blockedFlush = nil
        pendingBlocked = 0
        pendingFixedBars = nil
        innerScrollEnd?.cancel()
        innerScrollEnd = nil
        if isUserScrolling { isUserScrolling = false }
        if isPicking { isPicking = false; pickSelection = nil }
        spaVisitTask?.cancel()
        scrollRestoreTask?.cancel()
        guard hasWebView else { return }  // 한 번도 연 적 없는 복원 탭: 닫으려고 웹뷰를 만들지 않는다.
        webView.stopLoading()
        webView.pauseAllMediaPlayback()
        webView.setAllMediaPlaybackSuspended(true)
        webView.closeAllMediaPresentations {}
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: - 요소 숨기기

    func startPicking() {
        guard url != nil else { return }
        pickSelection = nil
        isPicking = true
        isBarCollapsed = false
        Task { _ = try? await webView.callAsyncJavaScript(ElementPicker.startScript, contentWorld: ElementPicker.world) }
    }

    func pickerDidSelect(_ selection: ElementPicker.Selection) {
        guard isPicking else { return }
        pickSelection = selection
    }

    /// 0 = 누른 요소, 클수록 감싸는 큰 영역.
    func setPickLevel(_ level: Int) {
        Task { _ = try? await webView.callAsyncJavaScript("window.__tpk && window.__tpk.setLevel(level)", arguments: ["level": level], contentWorld: ElementPicker.world) }
    }

    func cancelPicking() {
        isPicking = false
        pickSelection = nil
        Task { _ = try? await webView.callAsyncJavaScript("window.__tpk && window.__tpk.stop()", contentWorld: ElementPicker.world) }
    }

    /// 고른 영역을 숨기고 이 사이트 규칙으로 저장한다.
    func commitPick() async {
        defer { cancelPicking() }
        guard let host = url?.host(),
              let result = try? await webView.callAsyncJavaScript(
                "return window.__tpk ? [window.__tpk.selector(), window.__tpk.label()] : null", contentWorld: ElementPicker.world),
              let pair = result as? [Any], let selector = pair.first as? String, !selector.isEmpty,
              // 숨길 요소 선택자는 CSS 규칙에 그대로 들어가므로 규칙을 깨거나 덧붙이는 글자({ } ; < @)는 받지 않는다(L18).
              selector.count <= 1000, selector.rangeOfCharacter(from: CharacterSet(charactersIn: "{};<@\\")) == nil else { return }
        let label = pair.count > 1 ? (pair[1] as? String ?? "") : ""
        _ = try? await webView.callAsyncJavaScript(ElementPicker.hideNowScript, arguments: ["selector": selector], contentWorld: .page)
        HiddenElements.shared.add(selector, label: label, host: host, isPrivate: isPrivate)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// 숨긴 요소를 되돌렸을 때: 규칙을 다시 붙이고 새로 불러온다.
    func reloadAfterUnhide() {
        Task {
            // 규칙을 다시 컴파일해 붙인 뒤에 새로고침해야 되돌린 요소가 다시 보인다.
            await HiddenElements.shared.waitForRebuild()
            guard !isShutDown else { return }
            ContentBlocker.shared.apply(to: webView.configuration.userContentController, host: url?.host(), isPrivate: isPrivate,
                                        protectionPaused: isProtectionPaused(for: url?.host()))
            webView.reload()
        }
    }

    /// 사이트별 보호 설정이 바뀌었을 때.
    func reapplyContentRules() {
        ContentBlocker.shared.apply(to: webView.configuration.userContentController, host: url?.host(), isPrivate: isPrivate,
                                    protectionPaused: isProtectionPaused(for: url?.host()))
        webView.reload()
    }

    // MARK: 이번만 보호 끄기

    /// 이 탭에서만 보호를 잠시 끈 호스트. 저장하지 않는다:
    /// 다른 사이트로 가거나 탭을 닫으면(앱을 다시 켜도) 다시 켜진다. 사이트 예외(영구)와 따로 둔다.
    private(set) var protectionPausedSite: String?

    func isProtectionPaused(for host: String?) -> Bool {
        // 대표 도메인으로 넓히면 a.tistory.com → b.tistory.com처럼 운영자가 다른 곳까지 꺼진 채 간다(12/17 리뷰). 호스트 그대로.
        guard let paused = protectionPausedSite, let host else { return false }
        return host.lowercased() == paused
    }

    /// 이 탭·이 사이트에서 실제로 차단이 켜져 있는지(사이트 예외와 이번만 끄기를 함께 본다).
    var isProtectionActive: Bool {
        guard let host = url?.host() else { return true }
        return !isProtectionPaused(for: host) && SiteSettings.shared.isProtectionOn(host, isPrivate: isPrivate)
    }

    func pauseProtectionOnce() {
        guard let host = url?.host() else { return }
        protectionPausedSite = host.lowercased()
        reapplyContentRules()
    }

    func resumeProtection() {
        guard protectionPausedSite != nil else { return }
        protectionPausedSite = nil
        reapplyContentRules()
    }

    /// 사이트 보호를 직접(영구) 켜고 끌 때: 이번만 끄기는 거기서 끝낸다(켰는데 계속 꺼져 있지 않게, 12/17 리뷰).
    func setSiteProtection(_ on: Bool) {
        guard let host = url?.host() else { return }
        protectionPausedSite = nil
        SiteSettings.shared.setProtection(on, for: host, isPrivate: isPrivate)
        reapplyContentRules()
    }

    /// 텍스트 크기. 웹뷰 값을 그대로 읽으면 화면(메뉴의 %)이 바뀐 걸 알 수 없어 저장해 두고 웹뷰에 넣는다.
    private var zoomValue: CGFloat = 1
    var pageZoom: CGFloat {
        get { zoomValue }
        set {
            zoomValue = min(max(newValue, 0.5), 3.0)
            webView.pageZoom = zoomValue
            // 사이트별로 기억해 다음에 그 사이트를 열 때 같은 크기로(다른 사이트에는 번지지 않게).
            if let host = url?.host() { SiteSettings.shared.setPageZoom(zoomValue, for: host, isPrivate: isPrivate) }
        }
    }

    /// 데스크톱 사이트 전환: 맥 사파리 사용자 에이전트로 바꾸고 주소를 새로 연다.
    /// (reload만 하면 모바일 판이 그대로 남는 사이트가 많다. m. 주소는 데스크톱 주소로 바꿔 연다.)
    func toggleDesktopSite() {
        guard url?.isFileURL != true else { return }
        requestsDesktopSite.toggle()
        webView.customUserAgent = requestsDesktopSite ? Self.desktopUserAgent : nil
        guard var target = url else { return }
        if requestsDesktopSite, var components = URLComponents(url: target, resolvingAgainstBaseURL: false),
           let host = components.host, host.hasPrefix("m."), host.split(separator: ".").count > 2 {
            components.host = String(host.dropFirst(2))
            target = components.url ?? target
        }
        webView.load(URLRequest(url: target))
    }

    /// 모바일 UA를 Safari와 똑같이 맞춘다. WKWebView 기본 UA에는 "Version/… Safari/…"가 없어서
    /// 구글 등이 옛 브라우저로 보고 다르게 응답한다(Gmail 첨부파일 이름의 한글이 서버에서부터 "????"로 옴, 11/30 실기기).
    /// Safari와 같은 UA는 핑거프린팅으로 구별되기도 어렵다. Safari 버전 번호는 iOS 버전을 따른다.
    private static let safariApplicationName: String = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "Version/\(os.majorVersion).\(os.minorVersion) Mobile/15E148 Safari/604.1"
    }()

    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    func showFindInPage() {
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// 확인 카드에서 "앱 열기"를 눌렀을 때.
    func openPendingApp(rememberForSite: Bool) {
        guard let url = pendingAppURL else { return }
        // 카드가 뜬 뒤 다른 사이트로 옮겼으면 열지 않는다(L22).
        if let origin = pendingAppOrigin, let current = self.url?.host(), SiteSettings.siteKey(current) != SiteSettings.siteKey(origin),
           pendingAppSourceIsMainFrame {
            pendingAppURL = nil
            pendingAppOrigin = nil
            return
        }
        if rememberForSite, let host = pendingAppOrigin, let scheme = url.scheme {
            Self.allowAppOpen(for: host, scheme: scheme, isPrivate: isPrivate)
        }
        pendingAppURL = nil
        pendingAppOrigin = nil
        UIApplication.shared.open(url)
    }

    /// 이 사이트의 쿠키·저장소·캐시를 지운다.
    func clearSiteData() async {
        guard let host = url?.host() else { return }
        let store = webView.configuration.websiteDataStore
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { host == $0.displayName || host.hasSuffix("." + $0.displayName) }
        await store.removeData(ofTypes: types, for: matching)
        webView.reload()
    }

    /// HTTPS 실패 카드에서 "HTTP로 계속".
    func continueWithHTTP() {
        guard let url = httpsFailedURL, let host = url.host() else { return }
        HTTPSUpgrade.allowHTTP(for: host, isPrivate: isPrivate)
        httpsFailedURL = nil
        load(url)
    }

    /// HTTPS 실패 카드에서 "돌아가기".
    func dismissHTTPSFailure() {
        httpsFailedURL = nil
        if webView.canGoBack { webView.goBack() }
    }

    func goBack() {
        if let exit = shortsExitItem() { webView.go(to: exit) } else { webView.goBack() }
    }

    /// 유튜브 쇼츠에서 뒤로: 쇼츠는 넘길 때마다 기록이 하나씩 쌓여서, 뒤로 가면 홈이 아니라 직전 쇼츠로 갔다.
    /// 밀어서 뒤로 가면 WebKit이 예전 화면(홈) 사진을 먼저 보여 줘서 "홈인데 직전 쇼츠 소리가 나다가 그 쇼츠로 바뀜"으로 보였다
    /// (12/15 사용자 보고, 쇼츠를 오래 본 뒤). 유튜브 앱처럼 연달아 본 쇼츠를 건너뛰고 쇼츠에 들어오기 전 화면으로 간다.
    private func shortsExitItem() -> WKBackForwardListItem? {
        guard let current = webView.url, Self.isYouTubeShorts(current) else { return nil }
        return webView.backForwardList.backList.last { !Self.isYouTubeShorts($0.url) }
    }

    private static func isYouTubeShorts(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com") else { return false }
        return url.path().hasPrefix("/shorts/")
    }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }

    /// 맨 위에서 아래로 당기면 새로고침(Safari와 같게). 새 페이지가 그려지기 시작하거나 실패하면 동그라미를 거둔다.
    private func installPullToRefresh(on webView: WKWebView) {
        let control = UIRefreshControl()
        control.tintColor = UIColor(named: "AccentColor")
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, self.url != nil, !self.isShutDown else { control?.endRefreshing(); return }
            self.isBarCollapsed = false
            self.webView.reload()
            // 같은 문서를 캐시로 다시 그리는 등 완료 알림이 늦거나 안 오는 경우 대비(다시 당기면 이전 예약은 취소).
            self.refreshTimeout?.cancel()
            self.refreshTimeout = Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { control?.endRefreshing() }
            }
        }, for: .valueChanged)
        webView.scrollView.refreshControl = control
    }

    @ObservationIgnored private var refreshTimeout: Task<Void, Never>?

    private func endPullToRefresh() {
        refreshTimeout?.cancel()
        if let control = webView.scrollView.refreshControl, control.isRefreshing { control.endRefreshing() }
    }
    func stopLoading() {
        webView.stopLoading()
        endPullToRefresh()
    }

    fileprivate func updatePageColor() {
        // iOS 26 이전에는 WebKit이 정한 바탕색(뒤집기 전 색)이라 다크 모드면 뒤집어 맞춘다.
        // iOS 26+는 setTopColor에서 이미 뒤집은 색을 넣었다.
        let color = webView.underPageBackgroundColor
        pageColor = (!Self.usesObscuredInsets && isDarkModeApplied) ? color?.invertedForDarkMode : color
    }

    /// 읽기 모드용 본문 뽑기(`ReaderMode`). 받은 문서·빈 탭은 nil.
    func extractArticle() async -> ReaderArticle? {
        guard hasWebView, let url = webView.url, url.host() != nil, !isLoading || loadProgress > 0.5 else { return nil }
        return await ReaderMode.extract(from: webView)
    }

    // MARK: 사이트별 다크 모드

    /// 지금 문서가 실제로 뒤집혀 보이는지(사이트가 원래 어두우면 켜 둬도 false). `PageDarkMode` 스크립트가 알려 준다.
    @ObservationIgnored private var isDarkModeApplied = false
    @ObservationIgnored private var rawTopColor: UIColor?

    func darkModeDecided(applied: Bool) {
        guard applied != isDarkModeApplied else { return }
        isDarkModeApplied = applied
        if Self.usesObscuredInsets, let rawTopColor { setTopColor(rawTopColor) } else { updatePageColor() }
    }

    var isDarkModeOn: Bool {
        guard let host = url?.host() else { return false }
        return SiteSettings.shared.isDarkModeOn(host, isPrivate: isPrivate)
    }

    func setDarkMode(_ on: Bool) {
        guard let host = url?.host(), hasWebView else { return }
        SiteSettings.shared.setDarkMode(on, for: host, isPrivate: isPrivate)
        PageDarkMode.sync(webView.configuration.userContentController, enabled: on)
        PageDarkMode.applyNow(on, to: webView)
    }

    /// 웹뷰 속성이 바뀌었을 때(SPA 이동 포함). 아직 불러오지 않은 복원 탭은 저장된 주소·제목을 유지한다.
    private func syncFromObservation() {
        guard pendingRestore == nil, !isShutDown, webView.url != nil else { return }
        let urlChanged = url != webView.url
        let changed = urlChanged || title != (webView.title ?? "")
        if urlChanged, !webView.isLoading { handleSameDocumentNavigation(from: url) }
        syncState()
        if changed { markStateChanged() }
        if urlChanged, !webView.isLoading { scheduleSPAVisit() }
        // 주소만 바뀌는 이동(SPA)으로 다른 사이트가 되면 이전 페이지의 앱 열기 요청은 버린다(L22).
        if urlChanged, pendingAppURL != nil, let origin = pendingAppOrigin, let host = url?.host(),
           SiteSettings.siteKey(host) != SiteSettings.siteKey(origin), pendingAppSourceIsMainFrame {
            pendingAppURL = nil
            pendingAppOrigin = nil
        }
    }

    /// 주소만 바뀌는 페이지 이동(SPA, history.pushState)은 "다 불러옴" 알림이 오지 않아 방문 기록이 빠졌다.
    /// 주소가 바뀌고 1초 동안 그대로면(제목도 보통 그사이 바뀐다) 기록한다.
    @ObservationIgnored private var spaVisitTask: Task<Void, Never>?

    private func scheduleSPAVisit() {
        guard !isPrivate else { return }
        spaVisitTask?.cancel()
        let target = webView.url
        spaVisitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, !self.isShutDown, !self.webView.isLoading,
                  let url = self.webView.url, url == target, !url.isFileURL else { return }
            LibraryStore.shared?.recordVisit(url: url, title: self.webView.title ?? "")
            #if DEBUG
            NSLog("[History] SPA visit %@ (%@), latest=%@", url.absoluteString, self.webView.title ?? "", LibraryStore.shared?.history.first?.urlString ?? "-")
            #endif
        }
    }

    fileprivate func syncState() {
        url = webView.url
        title = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }
}

extension BrowserTab: WKNavigationDelegate {
    /// 웹 주소가 아닌 링크(다른 앱 스킴)는 막고 확인을 받는다. 사이트별 JavaScript·데스크톱 모드도 여기서 적용.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        guard let target = navigationAction.request.url, let scheme = target.scheme?.lowercased() else {
            return (.allow, preferences)
        }

        if navigationAction.shouldPerformDownload { return (.download, preferences) }
        // file://은 웹 브라우징에서 열지 않는다(앱 안 파일 노출 방지). "Tiptoe로 열기"로 받은 문서만 예외.
        if scheme == "file" { return (OpenedFiles.contains(target) ? .allow : .cancel, preferences) }
        // data:·javascript: 로 화면 전체를 바꾸는 이동은 막는다(가짜 로그인 페이지 등, 12/10 보안 리포트 M16).
        // 프레임 안의 data:와 data: 주소 다운로드는 그대로 둔다.
        let topLevel = navigationAction.targetFrame?.isMainFrame != false
        if topLevel && (scheme == "javascript" || (scheme == "data" && !navigationAction.shouldPerformDownload)) {
            return (.cancel, preferences)
        }
        let webSchemes: Set<String> = ["http", "https", "about", "data", "blob"]
        if !webSchemes.contains(scheme) {
            handleExternal(target, action: navigationAction)
            return (.cancel, preferences)
        }

        // targetFrame이 없으면 새 창(target=_blank) 요청이다: 이 탭에서 처리하지 않고 새 탭이 열린 뒤 그 탭이 처리한다.
        // (여기서 다시 불러오면 새 탭 대신 지금 탭이 바뀐다.)
        guard let targetFrame = navigationAction.targetFrame else { return (.allow, preferences) }
        let isMainFrame = targetFrame.isMainFrame
        if isMainFrame {
            isBackForwardLoad = navigationAction.navigationType == .backForward
            // 뒤로·앞으로 이동을 정할 때는 WebKit의 "지금 기록"이 이미 돌아갈 곳으로 바뀌어 있다: 저장하면 돌아갈 곳 위치를 덮어쓴다.
            if !isBackForwardLoad { rememberScrollOffset() }
        }
        // 링크를 직접 눌러 가는 이동은 그 누름을 다 쓴 것으로 본다: 이어지는 주소 정리(rewrite)·서버 리다이렉트·
        // 도착한 다른 사이트의 자동 이동이 그 누름으로 앱을 열지 못하게(오늘 리뷰).
        if isMainFrame, navigationAction.navigationType == .linkActivated { lastUserTapAt = nil; inheritedTapAt = nil }
        if isMainFrame, await openAsUniversalLink(target, action: navigationAction) { return (.cancel, preferences) }
        if isMainFrame, let rewritten = rewrite(target, for: navigationAction) {
            #if DEBUG
            NSLog("[NavTiming] rewrite %@ -> %@", target.absoluteString, rewritten.absoluteString)
            #endif
            webView.load(URLRequest(url: rewritten))
            return (.cancel, preferences)
        }

        if isMainFrame {
            preferences.preferredContentMode = requestsDesktopSite ? .desktop : .mobile
            if let host = target.host() {
                preferences.allowsContentJavaScript = SiteSettings.shared.isJavaScriptOn(host, isPrivate: isPrivate)
            }
            // 앱을 막 켰을 때: 차단 목록이 준비될 때까지 잠깐 기다렸다가 연다(보통 1초 안). 처음 설치처럼 오래 걸리면 먼저 열고 준비되면 다시 불러온다.
            policyGeneration += 1
            let generation = policyGeneration
            #if DEBUG
            navStart = .now
            #endif
            await ContentBlocker.shared.waitUntilReady(timeout: .seconds(2))
            #if DEBUG
            NSLog("[NavTiming] %@ policy type=%d redirectFromUs=%@", target.absoluteString, navigationAction.navigationType.rawValue, String(describing: navigationAction.request.value(forHTTPHeaderField: "Referer")))
            #endif
            // 기다리는 사이 새 이동이 시작됐거나 탭이 닫혔으면 이 이동은 버린다(지난 사이트 규칙을 붙이지 않게).
            guard generation == policyGeneration, !isShutDown else { return (.cancel, preferences) }
            // 이번만 끈 보호는 같은 사이트 안에서만: 다른 사이트로 가면 다시 켠다.
            if protectionPausedSite != nil, let host = target.host(), !isProtectionPaused(for: host) { protectionPausedSite = nil }
            ContentBlocker.shared.apply(to: webView.configuration.userContentController, host: target.host(), isPrivate: isPrivate,
                                        protectionPaused: isProtectionPaused(for: target.host()))
            let darkMode = target.host().map { SiteSettings.shared.isDarkModeOn($0, isPrivate: isPrivate) } ?? false
            PageDarkMode.sync(webView.configuration.userContentController, enabled: darkMode)
            if !ContentBlocker.shared.isAdsReady { loadedBeforeBlockerReady = true }
        }
        return (.allow, preferences)
    }

    /// 유니버설 링크(앱이 등록한 https 주소): 사용자가 눌러 다른 사이트로 넘어갈 때, 그 주소를 맡은 앱이 있으면 앱으로 연다.
    /// WKWebView는 Safari와 달리 스스로 앱을 열지 않아서, 모바일 신분증·은행 인증처럼 웹에서 앱으로 넘기는 단계가
    /// 웹페이지로만 열리고 앱이 뜨지 않았다(12/14 사용자 보고: 행안부 모바일 신분증, 하나은행).
    /// 범위는 Safari보다 좁게: 버튼을 누른 뒤 사이트가 스크립트로 넘기는 이동(인증 흐름)만 앱으로 연다.
    /// 사용자가 링크를 직접 누른 이동은 웹에서 연다(앱이 깔린 유튜브·쇼핑 링크마다 앱으로 튀지 않게, 12/14 결정).
    /// 같은 사이트 안의 이동, 뒤로·새로고침, 사용자가 누르지 않은 이동도 건드리지 않는다.
    private func openAsUniversalLink(_ target: URL, action: WKNavigationAction) async -> Bool {
        // 유니버설 링크는 https만. 시크릿 탭은 로그인된 앱으로 넘기지 않는다(시크릿에서 본 링크가 앱에 남지 않게).
        guard !isPrivate, exactURL == nil, target.scheme?.lowercased() == "https", let host = target.host()?.lowercased() else { return false }
        switch action.navigationType {
        case .backForward, .reload, .formResubmitted, .linkActivated: return false
        default: break
        }
        // 유니버설 링크는 GET 주소로만 열린다. POST 폼 제출을 앱에 넘기면 본문이 서버에 가지 않는다(오늘 리뷰).
        if let method = action.request.httpMethod, method.uppercased() != "GET" { return false }
        // 방금(3초 안) 메인 프레임에서 누른 버튼 뒤 스크립트가 이어 간 이동만. 광고 iframe의 이동은 제외.
        // 새 창은 페이지를 아직 열지 않은 첫 이동만 연 쪽의 누름을 쓴다(창 안 하위 프레임이 쓰지 못하게).
        let fromNewWindow = wasOpenedByPage && (url == nil || url?.absoluteString == "about:blank")
        guard action.sourceFrame.isMainFrame || fromNewWindow, hasRecentTap() else { return false }
        // 같은 호스트 안의 이동은 웹에서 계속(Safari와 같이 호스트 단위. Apple TN3155: 앱 전환은 다른 서브도메인으로).
        // 새 창은 아직 주소가 없으므로 연 탭의 주소로 본다.
        let from = (action.sourceFrame.request.url?.host() ?? url?.host() ?? openerTab?.url?.host())?.lowercased()
        if let from, from == host { return false }
        // 앱에 넘기는 주소에서도 추적 파라미터는 뺀다(웹으로 열 때와 같게).
        var handoff = target
        if SettingsKey.bool(SettingsKey.stripTrackingParameters), let cleaned = TrackingParameters.clean(target) { handoff = cleaned }
        // 앱을 여는 동안 겹쳐 온 다른 이동이 같은 누름을 쓰지 못하게 먼저 소비한다.
        // 맡은 앱이 없어 웹으로 계속 가면 돌려놓는다(인증 중간 주소를 거쳐 실제 앱 주소로 가는 흐름).
        let savedTap = (lastUserTapAt, inheritedTapAt)
        let resetCount = tapResetCount
        _ = consumeRecentTap()
        let opened = await UIApplication.shared.open(handoff, options: [.universalLinksOnly: true])
        guard !isShutDown else { return opened }
        if !opened, resetCount == tapResetCount, lastUserTapAt == nil, inheritedTapAt == nil { (lastUserTapAt, inheritedTapAt) = savedTap }
        #if DEBUG
        NSLog("[UniversalLink] %@ → %@", target.absoluteString, opened ? "app" : "web")
        #endif
        if opened { closeIfBlankPopup() }
        return opened
    }

    /// 페이지가 연 새 창이 웹 페이지를 하나도 열지 않은 채 앱으로 넘어갔으면 남은 빈 탭을 닫는다(바로 그 탭으로 넘어가지 않게 먼저 표시).
    private func closeIfBlankPopup() {
        guard wasOpenedByPage, url == nil || url?.absoluteString == "about:blank" else { return }
        becameDownload = true
        onRequestClose?(self)
    }

    private static func sameAddress(_ a: URL, _ b: URL) -> Bool {
        func key(_ url: URL) -> String {
            let path = url.path().isEmpty ? "/" : url.path()
            return [url.scheme?.lowercased() ?? "", url.host()?.lowercased() ?? "", String(url.port ?? 0), path, url.query() ?? ""].joined(separator: "|")
        }
        return key(a) == key(b)
    }

    /// 추적 파라미터 제거 + HTTPS 전환. 바꿀 게 없으면 nil.
    /// 뒤로/앞으로·새로고침·폼 전송(POST)은 기록과 입력을 지키기 위해 건드리지 않는다.
    private func rewrite(_ target: URL, for action: WKNavigationAction) -> URL? {
        switch action.navigationType {
        case .backForward, .reload, .formSubmitted, .formResubmitted: return nil
        default: break
        }
        if let method = action.request.httpMethod, method != "GET" { return nil }
        if let exact = exactURL {
            exactURL = nil
            // 다른 앱에서 받은 주소는 그대로 연다(기본 브라우저 요건). WebKit이 "a.com?x" → "a.com/?x"처럼 정규화해도 같은 주소로 본다.
            if Self.sameAddress(exact, target) { return nil }
        }

        var result = target
        // https://google.com@evil.com 처럼 앞에 다른 주소를 넣어 속이는 사용자 정보는 떼어 낸다(M20).
        if target.user() != nil, var parts = URLComponents(url: target, resolvingAgainstBaseURL: false) {
            parts.user = nil
            parts.password = nil
            if let stripped = parts.url { result = stripped }
        }
        if SettingsKey.bool(SettingsKey.stripTrackingParameters) {
            // 추적용 중간 주소(google.com/url?q= 등)와 AMP 뷰어 주소는 실제 주소로, 그다음 추적 파라미터를 지운다.
            let before = result
            // 중간 주소 안의 중간 주소도 끝까지(발자국 미리보기·공유와 같은 결과, 12/17 리뷰).
            result = TrackingParameters.fullyCleaned(result)
            if !isPrivate, result != before {
                ProtectionStats.shared.recordCleaned(TrackingParameters.removedCount(from: before, to: result))
            }
        }
        // 방금 https로 바꿔 보낸 사이트가 다시 http로 돌려보내면(서버가 http만 고집) 또 바꾸지 않는다(무한 리디렉션 방지).
        let bouncedBack = upgradedFromHTTP?.host() == result.host() && result.scheme == "http"
        if SettingsKey.bool(SettingsKey.httpsOnly), !bouncedBack, let upgraded = HTTPSUpgrade.upgradedURL(for: result, isPrivate: isPrivate) {
            upgradedFromHTTP = result
            result = upgraded
            if !isPrivate { ProtectionStats.shared.recordUpgrade() }
        }
        guard result != target else { return nil }
        #if DEBUG
        NSLog("[Rewrite] %@ -> %@", target.absoluteString, result.absoluteString)
        #endif
        return result
    }

    /// 다른 앱 열기.
    /// - 사용자가 직접 누른 링크(메인 프레임): iOS가 "~에서 열겠습니까?"를 묻기 때문에 바로 넘긴다(두 번 묻지 않게, 2026-11-24 피드백).
    /// - 페이지가 스스로 이동시키거나 광고 프레임 등 하위 프레임에서 온 요청: 우리 확인 카드를 띄운다(강제 앱 이동 방지).
    ///   카드에서 "이 사이트는 항상 허용"을 고른 사이트는 바로 넘긴다.
    private func handleExternal(_ target: URL, action: WKNavigationAction) {
        // 새 창(target=_blank, targetFrame 없음)은 링크를 누른 프레임(sourceFrame)으로 판단한다:
        // 광고 같은 하위 프레임의 새 창 링크가 확인 카드를 건너뛰지 않게.
        let isMainFrame = action.targetFrame?.isMainFrame ?? action.sourceFrame.isMainFrame
        // 버튼을 누른 뒤 스크립트가 앱 주소로 보내는 경우(인증 요청 → 앱 열기)도 사람이 누른 것으로 본다:
        // 메인 프레임이 보낸 이동이고, 3초 안에 사람이 메인 프레임을 누른 경우만. 한 번 누름으로 한 번만(1.0.5 리뷰, H4).
        // 전화·문자·FaceTime·메일은 스크립트가 보낸 경우 항상 확인 카드를 거친다(누른 링크만 바로).
        let sensitive: Set<String> = ["tel", "sms", "facetime", "facetime-audio", "mailto"]
        let fromMainFrame = action.sourceFrame.isMainFrame
        let userTapped = isMainFrame && fromMainFrame
            && (action.navigationType == .linkActivated
                || (!isPrivate && !sensitive.contains(target.scheme?.lowercased() ?? "") && consumeRecentTap()))
        let origin = action.sourceFrame.request.url?.host() ?? url?.host()
        if userTapped || Self.isAppOpenAllowed(for: origin, scheme: target.scheme ?? "", isPrivate: isPrivate) {
            UIApplication.shared.open(target)
            closeIfBlankPopup()
        } else {
            pendingAppOrigin = origin
            pendingAppSourceIsMainFrame = action.sourceFrame.isMainFrame
            pendingAppURL = target
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationGeneration += 1
        snapshotTask?.cancel()
        syncState()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // 새 문서: 지난 페이지의 바 색을 다크 모드 계산에 쓰지 않는다. 다크 모드가 꺼진 사이트면 여기서 뒤집기를 끈다
        // (이동을 정할 때 끄면 취소·다운로드로 끝난 이동에도 지금 페이지 바 색이 바뀌었다, 12/17 리뷰).
        rawTopColor = nil
        if !isDarkModeOn { darkModeDecided(applied: false) }
        startScrollRestoreIfNeeded()
        endPullToRefresh()
        #if DEBUG
        if let navStart { NSLog("[NavTiming] %@ commit %@", url?.host() ?? "-", String(describing: ContinuousClock.now - navStart)) }
        #endif
        if isPicking { isPicking = false; pickSelection = nil }
        if hasPlayingVideo { hasPlayingVideo = false }
        applyObscuredInset()
        // 사이트별 확대: 이 사이트에 기억해 둔 크기로(없으면 100%).
        if let host = webView.url?.host() {
            let zoom = CGFloat(SiteSettings.shared.pageZoom(for: host, isPrivate: isPrivate))
            if abs(zoom - zoomValue) > 0.001 { zoomValue = zoom; webView.pageZoom = zoom }
        }
        if blockedCount != 0 { blockedCount = 0 }
        if !blockedDomains.isEmpty { blockedDomains = [:] }
        spaVisitTask?.cancel()
        pendingDomains = [:]
        // 이전 페이지에서 세던 차단 수가 새 페이지에 더해지지 않게.
        blockedFlush?.cancel()
        blockedFlush = nil
        pendingBlocked = 0
        snapshotTask?.cancel()
        hasCommitted = true
        // 관성 스크롤 중에 페이지가 바뀌면 끝 알림이 오지 않아 "스크롤 중"에 멈출 수 있다: 새 페이지에서는 스크롤 상태를 초기화한다.
        innerScrollEnd?.cancel()
        innerScrollEnd = nil
        if isUserScrolling { isUserScrolling = false }
        applyPendingFixedBars()
        upgradedFromHTTP = nil
        if httpsFailedURL != nil { httpsFailedURL = nil }
        syncState()
        // 주소(url)는 KVO로 commit 전에 이미 바뀌어 있어서, 마지막으로 commit한 사이트와 비교한다(12/8 리뷰).
        let committedHost = url?.host()
        if committedHost != lastCommittedHost {
            lastCommittedHost = committedHost
            hasFixedTopBar = false
            hasFixedBottomBar = false
            favicon = FaviconLoader.shared.cachedIcon(for: url, isPrivate: isPrivate)
        }
        // iOS 26+: 이전 페이지 맨 위 색을 다음 페이지에 남기지 않는다(같은 사이트 안에서도, 새 페이지가 다시 알려 준다).
        if Self.usesObscuredInsets { webView.underPageBackgroundColor = nil }
        if isBarCollapsed { isBarCollapsed = false }
        if isPrivate { applyPrivateHiddenElements() }
        markStateChanged()
    }

    /// 시크릿 탭에서 숨긴 요소는 규칙 목록(디스크)에 넣지 않으므로 페이지마다 스타일로 넣는다.
    private func applyPrivateHiddenElements() {
        let selectors = HiddenElements.shared.privateSelectors(for: url?.host())
        guard !selectors.isEmpty else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(ElementPicker.hideNowScript,
                                                     arguments: ["selector": selectors.joined(separator: ", ")], contentWorld: .page)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        #if DEBUG
        if let navStart { NSLog("[NavTiming] %@ finish %@", webView.url?.host() ?? "-", String(describing: ContinuousClock.now - navStart)) }
        // 당겨서 새로고침 확인: 한 번 당긴 것처럼 실행하고, 다시 불러온 뒤 동그라미가 거둬졌는지 본다.
        if ProcessInfo.processInfo.arguments.contains("-pullTest"), !debugPulled, let control = webView.scrollView.refreshControl {
            debugPulled = true
            control.beginRefreshing()
            control.sendActions(for: .valueChanged)
            NSLog("[PullTest] pulled, refreshing=%@", control.isRefreshing ? "Y" : "N")
        } else if ProcessInfo.processInfo.arguments.contains("-pullTest"), debugPulled {
            NSLog("[PullTest] reloaded, refreshing=%@", webView.scrollView.refreshControl?.isRefreshing == true ? "Y" : "N")
        }
        // 하단 바 배치 판단 재료(PageLayoutWatcher): 페이지가 스스로 스크롤하는지, 아래·위 끝에 무엇이 있는지.
        if ProcessInfo.processInfo.arguments.contains("-layoutProbe") {
            Task {
                try? await Task.sleep(for: .seconds(4))
                let result = try? await webView.callAsyncJavaScript("""
                    const se = document.scrollingElement;
                    const at = (y) => document.elementsFromPoint(innerWidth / 2, y).slice(0, 6).map((el) => {
                      const out = [];
                      for (let n = el; n && n !== document.documentElement; n = n.parentElement) {
                        const cs = getComputedStyle(n);
                        if (cs.position !== 'static' || /(auto|scroll)/.test(cs.overflowY)) {
                          const r = n.getBoundingClientRect();
                          out.push(`${n.tagName}.${String(n.className).slice(0, 30)} ${cs.position} ov=${cs.overflowY} y=${Math.round(r.top)} h=${Math.round(r.height)} sh=${n.scrollHeight}`);
                        }
                      }
                      return out.slice(0, 4).join(' < ');
                    });
                    return JSON.stringify({ inner: innerHeight, docScroll: se.scrollHeight, bottom: at(innerHeight - 4), top: at(4) }, null, 1);
                    """, contentWorld: .page)
                NSLog("[LayoutProbe] %@ fixedTop=%@ fixedBottom=%@ %@", webView.url?.absoluteString ?? "-", hasFixedTopBar ? "Y" : "N", hasFixedBottomBar ? "Y" : "N", String(describing: result ?? "nil"))
                // 안쪽 스크롤 영역이 있으면 조금씩 내려 보고 바가 접히는지 본다.
                _ = try? await webView.callAsyncJavaScript("""
                    const all = [document.body, ...document.querySelectorAll('div,main,section')];
                    const el = all.find((n) => n && n.scrollHeight > n.clientHeight + 100 && /(auto|scroll)/.test(getComputedStyle(n).overflowY) && n.clientHeight > innerHeight * 0.5);
                    if (!el) return false;
                    for (let i = 0; i < 8; i++) { el.scrollTop += 40; await new Promise((r) => setTimeout(r, 30)); }
                    return true;
                    """, contentWorld: .page)
                try? await Task.sleep(for: .seconds(1))
                NSLog("[LayoutProbe] after inner scroll: collapsed=%@ scrolling=%@ fixedBottom=%@", isBarCollapsed ? "Y" : "N", isUserScrolling ? "Y" : "N", hasFixedBottomBar ? "Y" : "N")
            }
        }
        // 유튜브 광고 항목이 지워졌는지 확인(YouTubeAds): 원본 HTML에 광고 정보가 있었는지와 플레이어가 받은 값 비교.
        if ProcessInfo.processInfo.arguments.contains("-ytCheck"), webView.url?.host()?.hasSuffix("youtube.com") == true {
            Task {
                let result = try? await webView.callAsyncJavaScript("""
                    const html = await (await fetch(location.href)).text();
                    const r = window.ytInitialPlayerResponse;
                    return JSON.stringify({ htmlHasAds: html.includes('"adPlacements"'), hasPlayer: !!r,
                      playerHasAds: !!r && ('adPlacements' in r || 'playerAds' in r || 'adSlots' in r) });
                    """, contentWorld: .page)
                NSLog("[YouTubeAds] %@ %@", webView.url?.absoluteString ?? "-", String(describing: result ?? "nil"))
            }
        }
        #endif
        syncState()
        markStateChanged()
        updatePageColor()
        if webView.url?.host() != nil { PageDarkMode.reconcile(isDarkModeOn, in: webView) }
        // 탭 화면 미리보기: 다 불러온 화면을 찍어 둔다(그림·글꼴이 자리 잡게 잠깐 뒤에).
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.captureSnapshot()
        }
        // 받은 문서는 기록·파비콘을 남기지 않는다.
        if webView.url?.isFileURL == true { return }
        if !isPrivate, let url = webView.url {
            LibraryStore.shared?.recordVisit(url: url, title: webView.title ?? "")
        }
        let host = url?.host()
        let persist = !isPrivate
        Task {
            let icon = await FaviconLoader.shared.icon(for: webView, persist: persist)
            if self.url?.host() == host { self.favicon = icon }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        endPullToRefresh()
        syncState()
    }

    /// HTTP 기본 인증(공유기·내부 서버 관리 화면 등): 로그인 창을 띄운다. 그 밖의 인증은 시스템 기본 처리.
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let method = challenge.protectionSpace.authenticationMethod
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(method) else {
            return (.performDefaultHandling, nil)
        }
        guard challenge.previousFailureCount < 3, await dialogAllowed(),
              let login = await Presenter.login(host: challenge.protectionSpace.host, realm: challenge.protectionSpace.realm) else {
            return (.cancelAuthenticationChallenge, nil)
        }
        // 시크릿 탭은 이번 요청에만 쓰고, 일반 탭은 앱이 켜져 있는 동안만 기억한다(기기에 저장하지 않음).
        return (.useCredential, URLCredential(user: login.user, password: login.password, persistence: isPrivate ? .none : .forSession))
    }

    // MARK: 다운로드

    /// 응답을 화면에 띄울 수 없거나(압축 파일 등) 서버가 첨부로 보내면 내려받는다.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let isAttachment = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.trimmingCharacters(in: .whitespaces).lowercased()
            .hasPrefix("attachment") == true
        guard isAttachment || !navigationResponse.canShowMIMEType else { return .allow }
        if navigationResponse.isForMainFrame { return .download }
        // 하위 프레임(숨은 iframe)의 다운로드는 방금(5초 안) 사용자가 뭔가 눌렀을 때만 받는다:
        // 옛 사이트의 iframe 다운로드는 살리고, 광고 프레임이 저절로 파일을 내려받게 하는 건 막는다.
        guard let click = lastClickTexts, Date().timeIntervalSince(click.at) < 5 else { return .cancel }
        // 다른 사이트(광고·숨은 프레임)에서 오는 파일은 아무 데나 누른 직후라도 한 번 묻는다(12/10 보안 리포트 M19).
        let fileHost = navigationResponse.response.url?.host()
        if let fileHost, let pageHost = url?.host(), SiteSettings.siteKey(fileHost) != SiteSettings.siteKey(pageHost) {
            let name = navigationResponse.response.suggestedFilename ?? "파일"
            guard await Presenter.confirm(message: "\(fileHost)에서 ‘\(name)’을 내려받을까요?", host: pageHost) else { return .cancel }
        }
        return .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        startDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        startDownload(download)
    }

    private func startDownload(_ download: WKDownload) {
        // Gmail 첨부처럼 새 창으로 열자마자 다운로드가 된 경우: 빈 탭이 남지 않게 닫는다.
        // 웹뷰를 먼저 버리면 받는 중인 파일이 끊길 수 있어 다운로드가 끝난(또는 실패한) 뒤에 닫는다.
        let closesWhenDone = wasOpenedByPage && !hasCommitted
        if closesWhenDone { becameDownload = true }
        DownloadManager.shared.track(download, isPrivate: isPrivate, nameHints: recentClickTexts) { [weak self] in
            guard closesWhenDone, let self, !self.hasCommitted else { return }
            self.onRequestClose?(self)
        }
    }

    /// 1분 안에 누른 것만 힌트로 쓴다. 이 탭의 힌트 뒤에 연 탭의 힌트를 붙인다
    /// (새 창에서 열린 다운로드는 파일 이름이 연 탭 쪽 화면에 적혀 있다).
    private var recentClickTexts: [String] {
        var texts: [String] = []
        if let hint = lastClickTexts, Date().timeIntervalSince(hint.at) < 60 { texts += hint.texts }
        if let opener = openerTab, let hint = opener.lastClickTexts, Date().timeIntervalSince(hint.at) < 60 { texts += hint.texts }
        return texts
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        // 취소·실패한 뒤로 가기의 표시가 다음 이동에 남지 않게.
        isBackForwardLoad = false
        endPullToRefresh()
        syncState()
        // https로 바꿔 연 페이지가 실패하면 HTTP로 계속할지 묻는다.
        let code = (error as NSError).code
        // 실패한 주소가 https로 바꿔 보낸 바로 그 사이트일 때만 묻는다(다른 이동의 실패로 잘못 뜨지 않게).
        let failedHost = ((error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host()
        if code == NSURLErrorCancelled { return }
        // WebKit 102(정책 변경으로 중단): 우리가 주소를 고쳐 다시 보내거나 다운로드로 바뀐 경우라 실패가 아니다(12/8 리뷰).
        if (error as NSError).domain == "WebKitErrorDomain", code == 102 { return }
        // 인증서 오류(가로채기 의심)에는 "HTTP로 계속"을 권하지 않는다(12/10 보안 리포트 M4).
        let certificateErrors: Set<Int> = [NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
                                            NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
                                            NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired]
        if certificateErrors.contains(code) { upgradedFromHTTP = nil; return }
        if let original = upgradedFromHTTP, let failedHost, failedHost == original.host() {
            upgradedFromHTTP = nil
            httpsFailedURL = original
        }
    }
}

extension BrowserTab: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // 다른 앱 스킴을 새 창으로 열려는 경우: 빈 탭을 만들지 않고 앱 열기 규칙으로 처리한다.
        if let target = navigationAction.request.url, let scheme = target.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            if scheme != "file", scheme != "javascript" { handleExternal(target, action: navigationAction) }
            return nil
        }
        // data: 주소를 새 창으로 띄우는 것도 막는다(M16과 같은 이유).
        if navigationAction.request.url?.scheme?.lowercased() == "data" { return nil }
        // 링크를 누르지 않았는데 스크립트가 여는 새 창은 10초에 3개까지만(탭 폭탄 방지, 12/10 보안 리포트 M18).
        if navigationAction.navigationType != .linkActivated {
            let now = Date()
            scriptWindowTimes = scriptWindowTimes.filter { now.timeIntervalSince($0) < 10 }
            guard scriptWindowTimes.count < 3 else { return nil }
            scriptWindowTimes.append(now)
        } else {
            // 링크를 직접 눌러 연 새 창은 누름을 물려주지 않는다(그 창의 이동은 앱으로 넘기지 않음, 유니버설 링크 참고).
            lastUserTapAt = nil
        }
        return onRequestNewTab?(configuration, self)
    }


    // MARK: 링크 길게 누르기 메뉴
    // 기본 메뉴(열기·복사·공유·이미지 저장 등)는 그대로 두고, 링크면 위에 Tiptoe 항목을 얹는다:
    // 뒤에서 새 탭으로·시크릿 탭으로 열기, 추적 파라미터를 뺀 링크 복사·공유.

    // 1.0.2에 넣었지만 completionHandler 형식이 WKUIDelegate와 조금 달라(@MainActor @Sendable) 한 번도 불리지 않았다
    // ('nearly matches' 경고, 12/14 발견). 1단계에서 미리보기를 지키며 되살림(12/17).
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping @MainActor @Sendable (UIContextMenuConfiguration?) -> Void) {
        guard let link = elementInfo.linkURL, let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            // 링크가 아니면(전화·메일 등) WebKit 기본 메뉴 그대로.
            completionHandler(nil)
            return
        }
        let clean = TrackingParameters.shareable(link)
        let isPrivate = self.isPrivate
        // 미리보기: Safari처럼 링크 페이지를 작게 띄운다(같은 탭 모드의 저장소·차단 규칙). 누르면 이 탭에서 연다.
        let preview: UIContextMenuContentPreviewProvider = {
            LinkPreviewController(url: link, isPrivate: isPrivate)
        }
        completionHandler(UIContextMenuConfiguration(identifier: link as NSURL, previewProvider: preview) { [weak self] suggested in
            var ours: [UIMenuElement] = [
                UIAction(title: "새 탭에서 열기", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    self?.onOpenLinkInBackground?(link, false)
                },
            ]
            if !isPrivate {
                ours.append(UIAction(title: "시크릿 탭에서 열기", image: UIImage(systemName: "eye.slash")) { _ in
                    self?.onOpenLinkInBackground?(link, true)
                })
            }
            ours.append(UIAction(title: "링크 복사", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.url = clean
            })
            ours.append(UIAction(title: "공유…", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                Presenter.share([clean])
            })
            // 기본 항목 중 링크 복사·공유는 위의 깨끗한 링크 버전과 겹쳐서 뺀다(나머지: 열기, 이미지 저장·복사 등).
            let rest = suggested.filter { element in
                guard let action = element as? UIAction else { return true }
                let id = action.identifier.rawValue.lowercased()
                return !(id.contains("copy") && !id.contains("image")) && !id.contains("share")
            }
            return UIMenu(children: [UIMenu(title: Self.footprintTitle(for: link), options: .displayInline, children: ours),
                                     UIMenu(options: .displayInline, children: rest)])
        })
    }

    /// 발자국 미리보기: 링크를 열기 전에 붙어 있는 추적 항목을 메뉴 머리에 보여 준다(기기 안에서만 계산).
    static func footprintTitle(for link: URL) -> String {
        let names = TrackingParameters.footprint(of: link)
        guard !names.isEmpty else { return "추적 꼬리표가 없는 링크예요" }
        let shown = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " 외 \(names.count - 3)개" : "")
        let action = SettingsKey.bool(SettingsKey.stripTrackingParameters) ? "열거나 복사할 때 지워요" : "추적 파라미터 제거가 꺼져 있어요"
        return "추적 \(names.count)개가 붙어 있어요: \(shown)\n\(action)"
    }

    /// 미리보기를 누르면 그 링크를 이 탭에서 연다(Safari와 같게).
    func webView(_ webView: WKWebView, contextMenuForElement elementInfo: WKContextMenuElementInfo,
                 willCommitWithAnimator animator: any UIContextMenuInteractionCommitAnimating) {
        guard let link = elementInfo.linkURL else { return }
        animator.addCompletion { [weak self] in
            self?.webView.load(URLRequest(url: link))
        }
    }

    /// window.close(): 소셜 로그인·결제 팝업처럼 페이지가 연 창이 스스로 닫을 때.
    func webViewDidClose(_ webView: WKWebView) {
        guard wasOpenedByPage else { return }
        onRequestClose?(self)
    }

    // MARK: 웹페이지 대화상자 (alert · confirm · prompt)
    // 구현하지 않으면 WebKit이 바로 취소해서 "정말 삭제할까요?" 같은 확인이 조용히 실패한다.

    /// 시크릿 탭이 잠긴 동안(시크릿만 잠금) 띄우려는 대화상자는 잠금이 풀릴 때까지 기다린다.
    /// 잠금 화면에서 "일반 탭으로"를 눌러 인증 없이 빠져나가면 띄우지 않고 취소한다(시크릿 사이트·내용 노출 방지, 12/10 재리뷰).
    private func dialogAllowed() async -> Bool {
        guard isPrivate else { return true }
        let lock = AppLock.shared
        while lock.mode == .privateOnly, !lock.isPrivateUnlocked, AppLock.isAvailable {
            if !AppLockWindow.isShowing || isShutDown { return false }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return !isShutDown
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        guard await dialogAllowed() else { return }
        await Presenter.alert(message: message, host: frame.securityOrigin.host)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        #if DEBUG
        NSLog("[Dialog] confirm: %@", message)
        #endif
        guard await dialogAllowed() else { return false }
        return await Presenter.confirm(message: message, host: frame.securityOrigin.host)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard await dialogAllowed() else { return nil }
        return await Presenter.prompt(message: prompt, defaultText: defaultText, host: frame.securityOrigin.host)
    }

    // MARK: 카메라·마이크
    /// 안전한(https) 사이트의 요청만 iOS 확인을 거쳐 허용하고, http 페이지·http 페이지 안 프레임의 요청은 거절한다.
    /// 다른 사이트 프레임도 묻는다: 카드 발급·계좌 개설의 신분증 촬영은 인증 업체 iframe에서 카메라를 켠다
    /// (12/14 사용자 보고 — 예전엔 거절해서 카메라가 안 켜졌다). 페이지가 iframe에 `allow="camera"`를 줘야
    /// WebKit이 여기까지 묻는다(권한 정책). 다른 사이트 프레임은 카메라만 허용하고 마이크는 거절한다.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        // 잠긴 시크릿 탭이 띄우는 권한 창은 잠금이 풀릴 때까지 기다린다(대화상자와 같게).
        guard origin.protocol.lowercased() == "https", await dialogAllowed() else { return .deny }
        // 같은 출처 = 호스트와 포트가 같을 때(https 기본 포트는 0·443 둘 다로 온다).
        func port(_ p: Int?) -> Int { (p == nil || p == 0) ? 443 : p! }
        let sameOrigin = webView.url?.scheme?.lowercased() == "https"
            && origin.host.lowercased() == webView.url?.host()?.lowercased()
            && port(origin.port) == port(webView.url?.port)
        if !frame.isMainFrame, !sameOrigin {
            // 다른 사이트 프레임은 카메라만(신분증 촬영). 마이크는 계속 거절한다(1.0.5 리뷰).
            guard type == .camera, webView.url?.scheme?.lowercased() == "https" else { return .deny }
        }
        return .prompt
    }
}

extension BrowserTab: UIScrollViewDelegate {
    /// 사용자가 직접 끌 때만 판단한다. 맨 위·맨 아래에서는 항상 펼친다.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y
        defer { lastScrollOffset = offset }
        // 관성 스크롤을 손가락으로 멈추는 등 끝 알림이 빠진 경우를 대비한다.
        if isUserScrolling, !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating { scrollingEnded() }

        let top = -scrollView.adjustedContentInset.top
        let bottom = scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        if offset <= top + 4 {
            if isBarCollapsed { isBarCollapsed = false }
            return
        }
        if offset >= bottom - 4 {
            // 바가 접히며 웹페이지 크기가 바뀐 직후의 스크롤은 무시한다(접힘↔펼침 반복 방지).
            if isBarCollapsed, Date().timeIntervalSince(lastBarToggle) > 0.5 { isBarCollapsed = false }
            return
        }

        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        let delta = offset - lastScrollOffset
        if delta > 6, !isBarCollapsed {
            if !isPicking { isBarCollapsed = true }
        } else if delta < -6, isBarCollapsed {
            isBarCollapsed = false
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if !isUserScrolling { isUserScrolling = true }
        // 되살리기 시작 직후(밀어서 뒤로 가기의 끝자락)는 직접 스크롤로 치지 않는다.
        if Date().timeIntervalSince(restoreStartedAt) > 0.4 { userScrolledDuringRestore = true }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { DispatchQueue.main.async { self.scrollingEnded() } }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        DispatchQueue.main.async { self.scrollingEnded() }
    }

    private func scrollingEnded() {
        let scrollView = webView.scrollView
        guard !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating, innerScrollEnd == nil else { return }
        if isUserScrolling { isUserScrolling = false }
        applyPendingFixedBars()
        // 지금 화면의 위치를 기억해 둔다(뒤로 돌아왔을 때 되살리기용).
        if let key = webView.url?.absoluteString { storeScrollOffset(scrollView.contentOffset.y, for: key) }
    }

    /// 페이지 안쪽 영역이 스크롤됐다(`PageLayoutWatcher`). body 안쪽만 스크롤하는 사이트(티웨이 등)는 페이지 스크롤뷰가
    /// 움직이지 않아 위 판단이 돌지 않는다. 같은 규칙으로 바를 접고 펼치고, 멈출 때까지(0.4초 조용) 스크롤 중으로 본다:
    /// 이런 사이트는 바 앞에서 페이지가 끝나 바가 접히면 웹페이지 높이가 바뀌는데, 스크롤 도중에 바꾸면 손 뗄 때 링크가 눌린다(Gmail, 11/30).
    func innerScrolled(delta: Double, atTop: Bool, atBottom: Bool) {
        guard !isShutDown else { return }
        if !isUserScrolling { isUserScrolling = true }
        innerScrollEnd?.cancel()
        innerScrollEnd = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.innerScrollEnd = nil
            self.scrollingEnded()
        }
        if atTop {
            if isBarCollapsed { isBarCollapsed = false }
        } else if atBottom {
            if isBarCollapsed, Date().timeIntervalSince(lastBarToggle) > 0.5 { isBarCollapsed = false }
        } else if delta > 0, !isBarCollapsed {
            if !isPicking { isBarCollapsed = true }
        } else if delta < 0, isBarCollapsed {
            isBarCollapsed = false
        }
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        isBarCollapsed = false
        return true
    }
}
