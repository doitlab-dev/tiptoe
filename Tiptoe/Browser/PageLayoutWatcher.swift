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
      // 페이지 자체가 스크롤되지 않는 앱형 화면(네이버 클립 같은 전체 화면 영상, body 안쪽만 스크롤하는 티웨이·Gmail):
      // 바 밑에 깔면 아래쪽이 가려지고 스크롤 여백도 소용없으니 양쪽 끝 모두 고정 메뉴가 있는 것처럼 바 앞에서 끝낸다.
      // 한 번 앱형으로 본 문서는 바 높이 정도를 넘게 길어질 때만 되돌린다: 바 앞에서 끝내 웹뷰가 줄면
      // 그만큼 "스크롤된다"로 바뀌어 다시 늘리는 진동을 막는다(12/7 리뷰).
      let wasAppLike = false;
      const selfScrolls = () => {
        const se = document.scrollingElement || document.documentElement;
        return se.scrollHeight > innerHeight + (wasAppLike ? 140 : 8);
      };
      // 페이지 맨 위에 보이는 바탕색(투명이면 조상으로 올라가며). 상태바 뒤를 이 색으로 채운다(iOS 26+).
      const topColor = () => {
        for (let n = document.elementFromPoint(innerWidth / 2, 2); n; n = n.parentElement) {
          const c = getComputedStyle(n).backgroundColor;
          const m = c && c.startsWith('rgb') ? c.slice(c.indexOf('(') + 1, c.indexOf(')')).split(',').map((v) => parseFloat(v)) : null;
          if (m && m.length >= 3 && (m.length < 4 || m[3] > 0.9)) { return [m[0], m[1], m[2]]; }
        }
        return null;
      };
      let lastColor = '';
      const reportColor = () => {
        if (!document.body || scrollY > 4) { return; }
        const c = topColor();
        const key = c ? c.join(',') : '';
        if (c && key !== lastColor) { lastColor = key; window.webkit.messageHandlers.\(handlerName).postMessage({ type: 'topColor', rgb: c }); }
      };
      const check = () => {
        if (!document.body) { return; }
        reportColor();
        const appLike = !selfScrolls();
        wasAppLike = appLike;
        const state = { type: 'layout', top: appLike || fixedAt(4), bottom: appLike || fixedAt(innerHeight - 4) };
        const key = state.top + ',' + state.bottom;
        if (key !== last) { last = key; window.webkit.messageHandlers.\(handlerName).postMessage(state); }
      };
      // 안쪽 영역 스크롤: 페이지 스크롤뷰가 움직이지 않아 앱이 모르므로 방향을 알려 준다(바 접기·펼치기).
      // 화면 절반 이상인 큰 영역만(작은 가로 목록·드롭다운은 무시), 6px 넘게 움직였을 때만.
      const positions = new WeakMap();
      addEventListener('scroll', (e) => {
        const el = e.target;
        if (!el || el === document || el === document.documentElement || el === document.scrollingElement) { return; }
        if (!(el instanceof Element) || el.clientHeight < innerHeight * 0.5) { return; }
        const y = el.scrollTop;
        const prev = positions.has(el) ? positions.get(el) : y;
        const delta = y - prev;
        if (Math.abs(delta) < 6) { if (!positions.has(el)) { positions.set(el, y); } return; }
        positions.set(el, y);
        window.webkit.messageHandlers.\(handlerName).postMessage({
          type: 'innerScroll', delta,
          atTop: y <= 4, atBottom: y + el.clientHeight >= el.scrollHeight - 4,
        });
      }, { capture: true, passive: true });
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
        if body["type"] as? String == "topColor", let rgb = body["rgb"] as? [Double], rgb.count == 3 {
            tab.setTopColor(UIColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1))
            return
        }
        if body["type"] as? String == "innerScroll" {
            tab.innerScrolled(delta: body["delta"] as? Double ?? 0,
                              atTop: body["atTop"] as? Bool ?? false,
                              atBottom: body["atBottom"] as? Bool ?? false)
            return
        }
        let top = body["top"] as? Bool ?? false
        let bottom = body["bottom"] as? Bool ?? false
        #if DEBUG
        NSLog("[Layout] %@ top=%@ bottom=%@", webView.url?.host() ?? "-", top ? "Y" : "N", bottom ? "Y" : "N")
        #endif
        tab.updateFixedBars(top: top, bottom: bottom)
    }
}
