import Foundation
import WebKit

/// 추적용 중간 주소 풀기와 AMP 원본으로 열기. 설정의 "추적 파라미터 제거"를 따른다.
///
/// - 리디렉트 풀기: 구글 검색 결과·유튜브·페이스북 등은 링크를 자기 주소(`google.com/url?q=…`)로 감싸
///   누른 링크를 기록한 뒤 넘겨준다. 감싼 주소 안에 실제 주소가 그대로 들어 있으면 바로 그 주소로 간다.
/// - De-AMP: 구글 AMP 뷰어·AMP 캐시 주소(`google.com/amp/s/…`, `*.cdn.ampproject.org/c/s/…`)는 원래 사이트 주소로,
///   사이트가 직접 내놓은 AMP 페이지는 불러온 뒤 원본(canonical) 주소로 바꿔 연다.
enum LinkUnwrapper {
    /// 호스트(끝부분) → 실제 주소가 들어 있는 쿼리 이름과 경로 조건.
    private struct Rule {
        let host: String
        let path: String?
        let params: [String]
    }

    private static let rules: [Rule] = [
        Rule(host: "google.com", path: "/url", params: ["q", "url"]),
        Rule(host: "google.co.kr", path: "/url", params: ["q", "url"]),
        Rule(host: "youtube.com", path: "/redirect", params: ["q"]),
        Rule(host: "l.facebook.com", path: "/l.php", params: ["u"]),
        Rule(host: "lm.facebook.com", path: "/l.php", params: ["u"]),
        Rule(host: "l.instagram.com", path: nil, params: ["u"]),
        Rule(host: "l.threads.net", path: nil, params: ["u"]),
        Rule(host: "linkedin.com", path: "/redir/redirect", params: ["url"]),
        Rule(host: "steamcommunity.com", path: "/linkfilter/", params: ["url", "u"]),
        Rule(host: "disq.us", path: "/url", params: ["url"]),
        Rule(host: "slack-redir.net", path: "/link", params: ["url"]),
        Rule(host: "away.vk.com", path: "/away.php", params: ["to"]),
    ]

    /// 감싼 주소면 안의 실제 주소, 아니면 nil.
    static func unwrap(_ url: URL) -> URL? {
        guard let host = url.host()?.lowercased(),
              let rule = rules.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) else { return nil }
        if let path = rule.path {
            let actual = url.path()
            let boundary = path.hasSuffix("/") ? path : path + "/"
            guard actual == path || actual.hasPrefix(boundary) else { return nil }
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for name in rule.params {
            guard let value = items.first(where: { $0.name == name })?.value,
                  let inner = URL(string: value), let scheme = inner.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", inner.host() != nil else { continue }
            return inner
        }
        return nil
    }

    /// 구글 AMP 뷰어·AMP 캐시 주소면 원래 사이트 주소, 아니면 nil.
    static func deAMP(_ url: URL) -> URL? {
        guard let host = url.host()?.lowercased() else { return nil }
        let path = url.path()
        var rest: Substring?
        if host == "google.com" || host.hasSuffix(".google.com") || host == "google.co.kr" || host.hasSuffix(".google.co.kr") {
            // /amp/s/example.com/a → https://example.com/a, /amp/example.com/a → http(s)
            if path.hasPrefix("/amp/s/") { rest = path.dropFirst("/amp/s/".count) }
            else if path.hasPrefix("/amp/") { rest = path.dropFirst("/amp/".count) }
        } else if host.hasSuffix(".cdn.ampproject.org") {
            // /c/s/example.com/a, /v/s/example.com/a (문서·뷰어)
            for prefix in ["/c/s/", "/v/s/"] where path.hasPrefix(prefix) { rest = path.dropFirst(prefix.count) }
        }
        guard let rest, !rest.isEmpty, let target = URL(string: "https://" + rest + (url.query().map { "?" + $0 } ?? "")),
              target.host()?.contains(".") == true else { return nil }
        return target
    }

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
