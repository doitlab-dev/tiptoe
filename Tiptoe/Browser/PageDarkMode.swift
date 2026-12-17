import UIKit
import WebKit

/// 사이트별 다크 모드: 어두운 테마가 없는 밝은 사이트를 색 뒤집기로 어둡게 보여 준다.
///
/// 페이지 전체를 뒤집고(invert + hue-rotate로 색상은 유지) 사진·영상·캔버스·프레임은 한 번 더 뒤집어 원래 색으로 둔다.
/// 사이트가 원래 어두우면(시스템 다크 모드를 따르는 사이트 포함) 뒤집지 않는다: 바탕 밝기를 보고 스스로 꺼진다.
/// CSS로 넣은 배경 그림(인라인 style이 아닌 것)은 뒤집힌 채 보일 수 있다(색 뒤집기 방식의 한계).
/// 켠 사이트에서만 스크립트를 넣는다(`sync`). 격리 공간(`BackgroundPlayback.world`)에서 돌아 페이지가 볼 수 없다.
@MainActor
final class PageDarkMode: NSObject, WKScriptMessageHandler {
    static let shared = PageDarkMode()
    private static let handlerName = "tiptoeDarkMode"
    private static let marker = "/*tiptoe:dark-mode*/"
    private let tabs = NSMapTable<WKWebView, BrowserTab>.weakToWeakObjects()

    /// 다시 실행해도 안전하다(켜기 버튼에서 지금 페이지에 바로 넣을 때도 같은 코드를 쓴다).
    static let source = marker + """
    (() => {
      const ID = 'tiptoe-dark-mode';
      const post = (on) => { window.__tiptoeDarkState = on; try { window.webkit.messageHandlers.\(handlerName).postMessage(on); } catch (e) {} };
      // 이미 정한 문서(뒤로 가기 캐시에서 돌아온 페이지 등)는 다시 정하지 않고 알리기만 한다.
      if (window.__tiptoeDarkState !== undefined) { post(window.__tiptoeDarkState); return; }
      const root = document.documentElement;
      if (!root) return;
      let style = document.getElementById(ID);
      if (!style) {
        style = document.createElement('style');
        style.id = ID;
        style.textContent = `
          html { filter: invert(1) hue-rotate(180deg) !important; }
          :where(html) { background-color: #fff; }
          img, video, picture, canvas, iframe, embed, object, svg image, [style*="background-image"] {
            filter: invert(1) hue-rotate(180deg) !important;
          }
          picture img, picture video { filter: none !important; }
        `;
        root.appendChild(style);
      }
      // 사이트 바탕이 이미 어두우면 뒤집지 않는다. 바탕은 필터와 상관없이 원래 색으로 읽힌다.
      const lum = (c) => {
        const m = /rgba?\\(([^)]+)\\)/.exec(c || '');
        if (!m) return null;
        const p = m[1].split(/[\\s,\\/]+/).filter(Boolean).map(Number);
        if (p.length > 3 && p[3] === 0) return null;
        return (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) / 255;
      };
      // html 바탕은 위 규칙(:where(html) 흰색) 때문에 원래 색을 알 수 없으니 보지 않는다:
      // 화면 가운데 요소에서 위로 올라가며 처음 칠해진 바탕을 찾고, 없으면 글자 색·color-scheme으로 본다
      // (div#app에 어두운 바탕을 칠하는 SPA를 밝다고 보고 뒤집던 것, 12/17 리뷰).
      const paintedBackground = (el) => {
        for (let n = el; n && n !== root; n = n.parentElement) {
          const l = lum(getComputedStyle(n).backgroundColor);
          if (l !== null) return l;
        }
        return null;
      };
      const decide = () => {
        if (!style.isConnected) return;
        const probe = document.elementFromPoint(innerWidth / 2, innerHeight / 2) || document.body;
        let l = paintedBackground(probe);
        if (l === null && document.body) l = paintedBackground(document.body);
        let dark;
        if (l !== null) {
          dark = l < 0.35;
        } else {
          const text = document.body ? lum(getComputedStyle(document.body).color) : null;
          const scheme = (getComputedStyle(root).colorScheme || '').trim();
          dark = (text !== null && text > 0.6) || scheme === 'dark';
        }
        if (dark) style.remove();
        post(!dark);
      };
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', decide, { once: true });
      } else {
        decide();
      }
    })();
    """

    private static let script = WKUserScript(source: source, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: BackgroundPlayback.world)

    static func install(in controller: WKUserContentController) {
        controller.add(shared, contentWorld: BackgroundPlayback.world, name: handlerName)
    }

    func register(_ webView: WKWebView, tab: BrowserTab) {
        tabs.setObject(tab, forKey: webView)
    }

    /// 다음 문서부터 스크립트를 넣거나 뺀다. 메인 프레임 이동 직전에 호출.
    static func sync(_ controller: WKUserContentController, enabled: Bool) {
        let current = controller.userScripts
        let isInstalled = current.contains { $0.source.hasPrefix(marker) }
        guard isInstalled != enabled else { return }
        let others = current.filter { !$0.source.hasPrefix(marker) }
        controller.removeAllUserScripts()
        if enabled { controller.addUserScript(script) }
        for s in others { controller.addUserScript(s) }
    }

    private static let removeSource = """
    (() => { const s = document.getElementById('tiptoe-dark-mode'); if (s) s.remove();
      delete window.__tiptoeDarkState;
      try { window.webkit.messageHandlers.\(handlerName).postMessage(false); } catch (e) {} })();
    """

    /// 지금 페이지에 바로 켜거나 끈다(새로고침 없이). 켤 때는 처음부터 다시 정한다.
    static func applyNow(_ enabled: Bool, to webView: WKWebView) {
        let js = enabled ? "delete window.__tiptoeDarkState;" + source : removeSource
        webView.evaluateJavaScript(js, in: nil, in: BackgroundPlayback.world, completionHandler: nil)
    }

    /// 다 불러온 뒤: 문서 상태를 지금 설정에 맞춘다. 뒤로 가기 캐시로 돌아온 문서는 스크립트가 다시 돌지 않아,
    /// 그사이 다른 탭에서 설정을 바꿨으면 화면과 설정이 어긋났다(12/17 리뷰). 이미 정한 문서는 알리기만 한다.
    static func reconcile(_ enabled: Bool, in webView: WKWebView) {
        webView.evaluateJavaScript(enabled ? source : removeSource, in: nil, in: BackgroundPlayback.world, completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let webView = message.webView,
              let tab = tabs.object(forKey: webView), let on = message.body as? Bool else { return }
        tab.darkModeDecided(applied: on)
    }
}

extension UIColor {
    /// CSS `invert(1) hue-rotate(180deg)`를 거친 색(다크 모드로 뒤집은 페이지의 바 색을 맞출 때).
    var invertedForDarkMode: UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return self }
        let (ir, ig, ib) = (1 - r, 1 - g, 1 - b)
        // CSS hue-rotate 행렬(180도).
        let cosA: CGFloat = -1, sinA: CGFloat = 0
        func clamp(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
        let nr = (0.213 + cosA * 0.787 - sinA * 0.213) * ir + (0.715 - cosA * 0.715 - sinA * 0.715) * ig + (0.072 - cosA * 0.072 + sinA * 0.928) * ib
        let ng = (0.213 - cosA * 0.213 + sinA * 0.143) * ir + (0.715 + cosA * 0.285 + sinA * 0.140) * ig + (0.072 - cosA * 0.072 - sinA * 0.283) * ib
        let nb = (0.213 - cosA * 0.213 - sinA * 0.787) * ir + (0.715 - cosA * 0.715 + sinA * 0.715) * ig + (0.072 + cosA * 0.928 + sinA * 0.072) * ib
        return UIColor(red: clamp(nr), green: clamp(ng), blue: clamp(nb), alpha: a)
    }
}
