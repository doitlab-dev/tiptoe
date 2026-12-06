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
    let webView: WKWebView

    /// 속한 그룹. nil이면 "그룹 없음".
    var groupID: UUID?
    /// 마지막으로 본 시각 (오래 안 본 탭 정리용).
    var lastActiveAt = Date()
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
    /// 스크롤 중에 들어온 고정 메뉴 상태. 스크롤이 끝나면 적용한다.
    @ObservationIgnored private var pendingFixedBars: (top: Bool, bottom: Bool)?

    /// 고정 메뉴 상태가 바뀌면 웹페이지 영역 크기가 바뀐다. 손가락이 닿아 있거나 미끄러지는 중에 크기를 바꾸면
    /// WebKit이 스크롤을 놓치고 손을 뗄 때 탭으로 처리해 링크가 열린다(11/30 실기기, Gmail 목록). 그래서 스크롤이 끝난 뒤에 적용한다.
    func updateFixedBars(top: Bool, bottom: Bool) {
        let scrollView = webView.scrollView
        if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating {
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
    @ObservationIgnored private var pendingAppOrigin: String?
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
        let resolved: WKWebViewConfiguration
        if let given = configuration {
            // 페이지가 연 새 창: WebKit이 준 설정을 그대로 써야 하지만, 스크립트·차단 규칙을 담는 컨트롤러는
            // 부모 탭과 공유하면 한쪽의 사이트별 예외가 다른 쪽을 덮어쓰므로 새로 만든다.
            given.userContentController = WKUserContentController()
            Self.installScripts(in: given.userContentController)
            resolved = given
        } else {
            resolved = Self.makeConfiguration(isPrivate: isPrivate)
        }
        webView = WKWebView(frame: .zero, configuration: resolved)
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.delegate = self
        ContentBlocker.shared.register(webView.configuration.userContentController, isPrivate: isPrivate)
        BlockCounter.shared.register(webView, tab: self)
        ElementPicker.shared.register(webView, tab: self)
        observations = [
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            webView.observe(\.estimatedProgress) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.loadProgress = webView.estimatedProgress }
            },
            webView.observe(\.isLoading) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            },
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            webView.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            webView.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncFromObservation() } },
            // 페이지 바탕색이 바뀌면(다크 모드 전환 등) 상태바 뒤 색도 따라간다. 다 불러올 때 한 번만 읽으면
            // 시크릿 탭(어두운 화면)에서 다크 모드를 따르는 페이지의 상태바 뒤가 흰색으로 남았다(12/3).
            webView.observe(\.underPageBackgroundColor) { [weak self] _, _ in
                MainActor.assumeIsolated { if self?.pageColor != nil { self?.updatePageColor() } }
            },
        ]
        MediaWatcher.shared.register(webView, tab: self)
        DownloadNameHints.shared.register(webView, tab: self)
        PageLayoutWatcher.shared.register(webView, tab: self)
        #if DEBUG
        let hasWindow = UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow != nil }
        NSLog("[BrowserTab] web view created, key window exists: %@", hasWindow ? "yes" : "NO")
        #endif
    }

    /// 일반 탭은 기본 저장소를 공유하고, 시크릿 탭은 시크릿 세션마다 새 비영구 저장소를 쓴다.
    private static var privateDataStore = WKWebsiteDataStore.nonPersistent()

    /// 마지막 시크릿 탭을 닫았을 때: 다음 시크릿 세션은 새 저장소를 쓰게 바로 바꾸고,
    /// 이전 저장소의 쿠키·캐시·사이트 데이터를 지운다(지우는 도중에 새 시크릿 탭이 열려도 섞이지 않게).
    /// 시크릿에서 바꾼 사이트 설정·숨긴 요소·파비콘도 함께 버린다.
    /// 시크릿 탭에서 "이 사이트는 항상 허용"한 호스트 (기기에 남기지 않고 세션이 끝나면 버린다).
    private static var privateAppOpenHosts: Set<String> = []

    private static func allowAppOpen(for host: String, isPrivate: Bool) {
        if isPrivate {
            privateAppOpenHosts.insert(host)
            return
        }
        var hosts = UserDefaults.standard.stringArray(forKey: SettingsKey.appOpenAllowedHosts) ?? []
        if !hosts.contains(host) { hosts.append(host) }
        UserDefaults.standard.set(hosts, forKey: SettingsKey.appOpenAllowedHosts)
    }

    private static func isAppOpenAllowed(for host: String?, isPrivate: Bool) -> Bool {
        guard let host, !host.isEmpty else { return false }
        if isPrivate, privateAppOpenHosts.contains(host) { return true }
        return (UserDefaults.standard.stringArray(forKey: SettingsKey.appOpenAllowedHosts) ?? []).contains(host)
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

    private static func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? privateDataStore : .default()
        configuration.preferences.isFraudulentWebsiteWarningEnabled = SettingsKey.bool(SettingsKey.safeBrowsing)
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
        if SettingsKey.bool(SettingsKey.backgroundPlayback) {
            controller.addUserScript(backgroundPlaybackScript)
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
        guard webView.window != nil, let capturedURL = url, !isShutDown, !webView.isLoading else { return }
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

    func recordBlocked() {
        guard !isShutDown else { return }
        pendingBlocked += 1
        guard blockedFlush == nil else { return }
        blockedFlush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            // 페이지가 바뀌거나 탭이 닫혀 취소됐으면 아무것도 하지 않는다(새 페이지의 예약을 지우지 않게).
            guard let self, !Task.isCancelled, !isShutDown else { return }
            let count = pendingBlocked
            pendingBlocked = 0
            blockedFlush = nil
            blockedCount += count
            if !isPrivate { ProtectionStats.shared.record(count) }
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

    /// 유리 바가 덮는 만큼 페이지에 여백을 준다 (페이지 끝과 사이트의 고정 메뉴가 바 위에 오도록).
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
        if isUserScrolling { isUserScrolling = false }
        if isPicking { isPicking = false; pickSelection = nil }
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
              let pair = result as? [Any], let selector = pair.first as? String, !selector.isEmpty else { return }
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
            ContentBlocker.shared.apply(to: webView.configuration.userContentController, host: url?.host(), isPrivate: isPrivate)
            webView.reload()
        }
    }

    /// 사이트별 보호 설정이 바뀌었을 때.
    func reapplyContentRules() {
        ContentBlocker.shared.apply(to: webView.configuration.userContentController, host: url?.host(), isPrivate: isPrivate)
        webView.reload()
    }

    /// 텍스트 크기. 웹뷰 값을 그대로 읽으면 화면(메뉴의 %)이 바뀐 걸 알 수 없어 저장해 두고 웹뷰에 넣는다.
    private var zoomValue: CGFloat = 1
    var pageZoom: CGFloat {
        get { zoomValue }
        set {
            zoomValue = min(max(newValue, 0.5), 3.0)
            webView.pageZoom = zoomValue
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
        if rememberForSite, let host = pendingAppOrigin {
            Self.allowAppOpen(for: host, isPrivate: isPrivate)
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

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }
    func stopLoading() { webView.stopLoading() }

    fileprivate func updatePageColor() {
        pageColor = webView.underPageBackgroundColor
    }

    /// 웹뷰 속성이 바뀌었을 때(SPA 이동 포함). 아직 불러오지 않은 복원 탭은 저장된 주소·제목을 유지한다.
    private func syncFromObservation() {
        guard pendingRestore == nil, !isShutDown, webView.url != nil else { return }
        let changed = url != webView.url || title != (webView.title ?? "")
        syncState()
        if changed { markStateChanged() }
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
        let webSchemes: Set<String> = ["http", "https", "about", "data", "blob", "javascript"]
        if !webSchemes.contains(scheme) {
            handleExternal(target, action: navigationAction)
            return (.cancel, preferences)
        }

        // targetFrame이 없으면 새 창(target=_blank) 요청이다: 이 탭에서 처리하지 않고 새 탭이 열린 뒤 그 탭이 처리한다.
        // (여기서 다시 불러오면 새 탭 대신 지금 탭이 바뀐다.)
        guard let targetFrame = navigationAction.targetFrame else { return (.allow, preferences) }
        let isMainFrame = targetFrame.isMainFrame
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
            ContentBlocker.shared.apply(to: webView.configuration.userContentController, host: target.host(), isPrivate: isPrivate)
            if !ContentBlocker.shared.isAdsReady { loadedBeforeBlockerReady = true }
        }
        return (.allow, preferences)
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
        if SettingsKey.bool(SettingsKey.stripTrackingParameters), let cleaned = TrackingParameters.clean(result) {
            result = cleaned
        }
        // 방금 https로 바꿔 보낸 사이트가 다시 http로 돌려보내면(서버가 http만 고집) 또 바꾸지 않는다(무한 리디렉션 방지).
        let bouncedBack = upgradedFromHTTP?.host() == result.host() && result.scheme == "http"
        if SettingsKey.bool(SettingsKey.httpsOnly), !bouncedBack, let upgraded = HTTPSUpgrade.upgradedURL(for: result, isPrivate: isPrivate) {
            upgradedFromHTTP = result
            result = upgraded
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
        let userTapped = action.navigationType == .linkActivated && isMainFrame
        let origin = action.sourceFrame.request.url?.host() ?? url?.host()
        if userTapped || Self.isAppOpenAllowed(for: origin, isPrivate: isPrivate) {
            UIApplication.shared.open(target)
        } else {
            pendingAppOrigin = origin
            pendingAppURL = target
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationGeneration += 1
        snapshotTask?.cancel()
        syncState()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        #if DEBUG
        if let navStart { NSLog("[NavTiming] %@ commit %@", url?.host() ?? "-", String(describing: ContinuousClock.now - navStart)) }
        #endif
        if isPicking { isPicking = false; pickSelection = nil }
        if hasPlayingVideo { hasPlayingVideo = false }
        if blockedCount != 0 { blockedCount = 0 }
        // 이전 페이지에서 세던 차단 수가 새 페이지에 더해지지 않게.
        blockedFlush?.cancel()
        blockedFlush = nil
        pendingBlocked = 0
        snapshotTask?.cancel()
        hasCommitted = true
        // 관성 스크롤 중에 페이지가 바뀌면 끝 알림이 오지 않아 "스크롤 중"에 멈출 수 있다.
        scrollingEnded()
        upgradedFromHTTP = nil
        if httpsFailedURL != nil { httpsFailedURL = nil }
        let previousHost = url?.host()
        syncState()
        if url?.host() != previousHost {
            hasFixedTopBar = false
            hasFixedBottomBar = false
            favicon = FaviconLoader.shared.cachedIcon(for: url, isPrivate: isPrivate)
        }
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
        syncState()
    }

    /// HTTP 기본 인증(공유기·내부 서버 관리 화면 등): 로그인 창을 띄운다. 그 밖의 인증은 시스템 기본 처리.
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let method = challenge.protectionSpace.authenticationMethod
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(method) else {
            return (.performDefaultHandling, nil)
        }
        guard challenge.previousFailureCount < 3,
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
        if let click = lastClickTexts, Date().timeIntervalSince(click.at) < 5 { return .download }
        return .cancel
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
        syncState()
        // https로 바꿔 연 페이지가 실패하면 HTTP로 계속할지 묻는다.
        let code = (error as NSError).code
        // 실패한 주소가 https로 바꿔 보낸 바로 그 사이트일 때만 묻는다(다른 이동의 실패로 잘못 뜨지 않게).
        let failedHost = ((error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host()
        if code == NSURLErrorCancelled { return }
        if let original = upgradedFromHTTP, failedHost == nil || failedHost == original.host() {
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
        return onRequestNewTab?(configuration, self)
    }

    /// window.close(): 소셜 로그인·결제 팝업처럼 페이지가 연 창이 스스로 닫을 때.
    func webViewDidClose(_ webView: WKWebView) {
        guard wasOpenedByPage else { return }
        onRequestClose?(self)
    }

    // MARK: 웹페이지 대화상자 (alert · confirm · prompt)
    // 구현하지 않으면 WebKit이 바로 취소해서 "정말 삭제할까요?" 같은 확인이 조용히 실패한다.

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        await Presenter.alert(message: message, host: frame.securityOrigin.host)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        #if DEBUG
        NSLog("[Dialog] confirm: %@", message)
        #endif
        return await Presenter.confirm(message: message, host: frame.securityOrigin.host)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        await Presenter.prompt(message: prompt, defaultText: defaultText, host: frame.securityOrigin.host)
    }

    // MARK: 카메라·마이크
    /// 안전한(https) 사이트의 요청만 iOS 확인을 거쳐 허용하고, http 페이지·다른 사이트 프레임의 요청은 거절한다.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        guard origin.protocol == "https" else { return .deny }
        if !frame.isMainFrame, origin.host != webView.url?.host() { return .deny }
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
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { DispatchQueue.main.async { self.scrollingEnded() } }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        DispatchQueue.main.async { self.scrollingEnded() }
    }

    private func scrollingEnded() {
        let scrollView = webView.scrollView
        guard !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating else { return }
        if isUserScrolling { isUserScrolling = false }
        applyPendingFixedBars()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        isBarCollapsed = false
        return true
    }
}
