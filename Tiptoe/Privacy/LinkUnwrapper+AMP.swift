import Foundation
import WebKit

extension LinkUnwrapper {
    /// 사이트가 직접 내놓은 AMP 페이지(<html amp> / <html ⚡>)면 원본 주소로 바꿔 연다.
    /// 같은 주소로 두 번 넘기지 않게 표시를 남긴다(원본이 다시 AMP로 보내는 사이트에서 되풀이 방지).
    @MainActor static let canonicalScript = WKUserScript(source: """
    (() => {
      const html = document.documentElement;
      if (!html || !(html.hasAttribute('amp') || html.hasAttribute('⚡'))) return;
      const link = document.querySelector('link[rel="canonical"]');
      if (!link || !link.href) return;
      let target;
      try { target = new URL(link.href, location.href); } catch (_) { return; }
      if (!/^https?:$/.test(target.protocol) || target.href === location.href) return;
      const key = 'tiptoe-deamp:' + target.href;
      try { if (sessionStorage.getItem(key)) return; sessionStorage.setItem(key, '1'); } catch (_) { return; }
      location.replace(target.href);
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: BackgroundPlayback.world)
}
