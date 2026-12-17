import Foundation
import WebKit

/// 페이지 안에서 실패한 요청을 받아, 차단 목록 도메인이면 그 탭의 "막은 수"를 올린다.
/// WebKit은 콘텐츠 차단이 몇 번 동작했는지 알려주지 않아서 이렇게 센다(근사치).
@MainActor
final class BlockCounter: NSObject, WKScriptMessageHandler {
    static let shared = BlockCounter()
    static let handlerName = "tiptoeBlocked"

    private let tabs = NSMapTable<WKWebView, BrowserTab>.weakToWeakObjects()

    /// 요소(이미지·스크립트·iframe 등) 로드 실패를 모은다. 같은 주소는 한 번만 보낸다.
    ///
    /// 페이지가 볼 수 없는 격리 공간(`BackgroundPlayback.world`)에서 돈다. 예전에는 페이지 공간에서
    /// fetch/XHR까지 바꿔 끼웠는데, 그러면 사이트가 `window.__tiptoeBlockWatch`나 메시지 핸들러 이름으로
    /// Tiptoe 사용자를 알아낼 수 있었다(12/1 리뷰). 격리 공간에서는 페이지의 fetch/XHR을 볼 수 없어
    /// 그쪽 실패는 세지 않는다(막은 수는 원래 근사치).
    static let userScript = WKUserScript(source: """
    (() => {
      const seen = new Set();
      window.addEventListener('error', (e) => {
        try {
          const t = e.target;
          if (!t || t === window) return;
          const u = t.currentSrc || t.src || t.href;
          if (!u || seen.size > 2000) return;
          const abs = new URL(String(u), location.href).href;
          if (seen.has(abs)) return;
          seen.add(abs);
          window.webkit.messageHandlers.\(handlerName).postMessage(abs);
        } catch (_) {}
      }, true);
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: BackgroundPlayback.world)

    /// 새 설정(시크릿·일반 공통)에 스크립트와 핸들러를 한 번만 붙인다.
    static func install(in controller: WKUserContentController) {
        controller.addUserScript(userScript)
        controller.add(shared, contentWorld: BackgroundPlayback.world, name: handlerName)
    }

    func register(_ webView: WKWebView, tab: BrowserTab) {
        tabs.setObject(tab, forKey: webView)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = tabs.object(forKey: webView),
              let string = message.body as? String, let host = URL(string: string)?.host(),
              ContentBlocker.shared.isBlockedHost(host) else { return }
        // 차단이 꺼진 사이트·설정에서는 실패한 요청을 막은 수로 세지 않는다(12/8 리뷰).
        let pageHost = webView.url?.host()
        guard ContentBlocker.Kind.ads.isEnabled || ContentBlocker.Kind.privacy.isEnabled,
              pageHost.map({ SiteSettings.shared.isProtectionOn($0, isPrivate: tab.isPrivate) }) ?? true,
              !tab.isProtectionPaused(for: pageHost) else { return }
        tab.recordBlocked(host: host)
    }
}
