import WebKit

/// 페이지 위·아래 끝에 고정된 메뉴(유튜브 하단 탭 등)가 있는지 살핀다.
/// 없으면 웹페이지를 유리 바 밑까지 깔아 내용이 비치게 하고, 있으면 바 앞에서 페이지를 끝내 메뉴가 가려지지 않게 한다.
/// (WebKit 공개 API로는 고정 요소를 바 위로 올릴 방법이 없다.)
@MainActor
final class PageLayoutWatcher: NSObject, WKScriptMessageHandler {
    static let shared = PageLayoutWatcher()
    static let handlerName = "tiptoeLayout"

    private let tabs = NSMapTable<WKWebView, BrowserTab>.weakToWeakObjects()

    private static let script = WKUserScript(source: """
    (() => {
      let last = null;
      const fixedAt = (y) => {
        // 겹친 요소들은 조상이 겹치므로 한 번 본 노드는 건너뛴다(getComputedStyle 호출 수를 줄임).
        const seen = new Set();
        for (const el of document.elementsFromPoint(innerWidth / 2, y)) {
          for (let n = el; n && n !== document.body && n !== document.documentElement; n = n.parentElement) {
            if (seen.has(n)) { break; }
            seen.add(n);
            const cs = getComputedStyle(n);
            if (cs.position !== 'fixed' && cs.position !== 'sticky') { continue; }
            const r = n.getBoundingClientRect();
            if (r.height < innerHeight * 0.5 && r.width > innerWidth * 0.6 && cs.visibility !== 'hidden' && cs.opacity !== '0') { return true; }
          }
        }
        return false;
      };
      const check = () => {
        if (!document.body) { return; }
        const state = { top: fixedAt(4), bottom: fixedAt(innerHeight - 4) };
        const key = state.top + ',' + state.bottom;
        if (key !== last) { last = key; window.webkit.messageHandlers.\(handlerName).postMessage(state); }
      };
      let timer = null;
      const soon = () => { clearTimeout(timer); timer = setTimeout(check, 400); };
      addEventListener('load', soon);
      addEventListener('resize', soon);
      addEventListener('scroll', soon, { passive: true });
      document.addEventListener('DOMContentLoaded', soon);
      let count = 0;
      const interval = setInterval(() => { check(); if (++count > 8) { clearInterval(interval); } }, 1200);
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: BackgroundPlayback.world)

    static func install(in controller: WKUserContentController) {
        controller.addUserScript(script)
        controller.add(shared, contentWorld: BackgroundPlayback.world, name: handlerName)
    }

    func register(_ webView: WKWebView, tab: BrowserTab) {
        tabs.setObject(tab, forKey: webView)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = tabs.object(forKey: webView),
              let body = message.body as? [String: Any] else { return }
        let top = body["top"] as? Bool ?? false
        let bottom = body["bottom"] as? Bool ?? false
        tab.updateFixedBars(top: top, bottom: bottom)
    }
}
