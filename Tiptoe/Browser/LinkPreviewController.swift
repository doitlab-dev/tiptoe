import UIKit
import WebKit

/// 링크를 길게 눌렀을 때 뜨는 미리보기(Safari처럼 링크 페이지를 작게 보여 준다).
/// 탭과 같은 모드(일반/시크릿)의 저장소·차단 규칙을 쓴다. 미리보기는 누르기 전에는 다른 동작을 하지 않는다.
final class LinkPreviewController: UIViewController {
    private let url: URL
    private let isPrivate: Bool
    private var webView: WKWebView?

    init(url: URL, isPrivate: Bool) {
        self.url = url
        self.isPrivate = isPrivate
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 0, height: 560)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        // 추적 파라미터를 뺀 주소로, HTTPS 강제가 켜져 있으면 https로 미리 본다(탭에서 열 때와 같게).
        // 중간 추적 주소·AMP 주소로 미리 요청하지 않게 끝까지 푼다(12/17 리뷰).
        var target = SettingsKey.bool(SettingsKey.stripTrackingParameters) ? TrackingParameters.fullyCleaned(url) : url
        if let upgraded = HTTPSUpgrade.upgradedURL(for: target, isPrivate: isPrivate) { target = upgraded }

        let configuration = BrowserTab.makeConfiguration(isPrivate: isPrivate)
        // 미리보기는 늘 일회용 저장소로: 일반 탭의 쿠키·로그인을 싣지 않고, 본 흔적도 남기지 않는다
        // (일반 탭에서 길게 눌러 "시크릿 탭에서 열기"를 고르기 전에 일반 세션으로 접속하던 것, 12/17 리뷰).
        configuration.websiteDataStore = .nonPersistent()
        // 사이트별 JavaScript 끄기도 지킨다(웹뷰를 만들기 전에 정해야 적용된다).
        if let host = target.host() {
            configuration.defaultWebpagePreferences.allowsContentJavaScript = SiteSettings.shared.isJavaScriptOn(host, isPrivate: isPrivate)
        }
        // 탭과 같은 차단 규칙(광고·추적기·쿠키 배너, 사이트 예외).
        ContentBlocker.shared.apply(to: configuration.userContentController, host: target.host(), isPrivate: isPrivate)

        let webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isUserInteractionEnabled = false
        view.addSubview(webView)
        self.webView = webView
        webView.load(URLRequest(url: target))
    }

    deinit {
        MainActor.assumeIsolated {
            webView?.stopLoading()
        }
    }
}
