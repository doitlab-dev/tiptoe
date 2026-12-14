import WebKit

/// 다운로드 파일 이름 힌트: 사용자가 누른 링크·버튼 주변에 적힌 글자를 잠깐 기억해 둔다.
///
/// Gmail 첨부파일은 서버가 `filename="????.pdf"`처럼 한글을 물음표로 바꿔 보낸다(11/30 진단, UA·언어를 Safari와 같게 해도 동일).
/// Safari는 화면에 적힌 이름(링크의 `download` 속성, 첨부파일 칩 글자)을 쓰기 때문에 멀쩡하다.
/// 그래서 누른 요소와 그 조상들의 `download`·`aria-label`·`title`·글자, 페이지 제목을 모아 두었다가
/// 서버가 준 이름이 망가졌을 때만 같은 확장자로 끝나는 이름을 찾아 쓴다. 기기 밖으로 보내지 않는다.
@MainActor
final class DownloadNameHints: NSObject, WKScriptMessageHandler {
    static let shared = DownloadNameHints()
    static let handlerName = "tiptoeLinkHint"

    private let tabs = NSMapTable<WKWebView, BrowserTab>.weakToWeakObjects()

    private static let script = WKUserScript(source: """
    (() => {
      const pick = (e) => {
        const texts = [];
        let n = e.target instanceof Element ? e.target : e.target && e.target.parentElement;
        for (let depth = 0; n && depth < 8; depth++, n = n.parentElement) {
          for (const attr of ['download', 'aria-label', 'title', 'data-tooltip']) {
            const v = n.getAttribute && n.getAttribute(attr);
            if (v) { texts.push(v); }
          }
          const t = (n.innerText || '').trim();
          if (t && t.length < 300) { texts.push(t); }
        }
        if (document.title) { texts.push(document.title); }
        try { window.webkit.messageHandlers.\(handlerName).postMessage({ texts: texts.slice(0, 40), trusted: e.isTrusted === true }); } catch (_) {}
      };
      document.addEventListener('click', pick, true);
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: BackgroundPlayback.world)

    static func install(in controller: WKUserContentController) {
        controller.addUserScript(script)
        controller.add(shared, contentWorld: BackgroundPlayback.world, name: handlerName)
    }

    func register(_ webView: WKWebView, tab: BrowserTab) {
        tabs.setObject(tab, forKey: webView)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = tabs.object(forKey: webView),
              let body = message.body as? [String: Any], let texts = body["texts"] as? [String] else { return }
        tab.lastClickTexts = (texts, Date())
        // 앱 열기 승인용: 사람이 실제로 누른(isTrusted) 메인 프레임 클릭만. 광고 iframe·스크립트가 만든 클릭은 제외(1.0.5 리뷰, H4).
        if body["trusted"] as? Bool == true, message.frameInfo.isMainFrame { tab.lastUserTapAt = Date() }
    }

    /// 힌트 글자들에서 `.ext`로 끝나는 파일 이름을 찾는다. 물음표만 있는 이름은 버린다.
    static func filename(from texts: [String], extension ext: String) -> String? {
        guard !ext.isEmpty else { return nil }
        // 파일 이름에 쓸 수 없는 문자(줄바꿈·/·\·:·*·?·"·<·>·|)가 아닌 글자들 + ".확장자"
        let pattern = #"[^\n\r\t/\\:*?"<>|]{1,180}\."# + NSRegularExpression.escapedPattern(for: ext) + #"(?![A-Za-z])"#  // 뒤에 바로 크기 숫자가 붙는 경우("….pdf120 KB")도 잡는다
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        for text in texts {
            for line in text.components(separatedBy: .newlines) {
                let ns = line as NSString
                guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                var name = ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)
                // "다운로드 보고서.pdf", "Download 보고서.pdf" 같은 버튼 설명 앞말을 뗀다.
                for prefix in ["다운로드:", "다운로드", "첨부파일:", "첨부파일", "Download:", "Download", "Attachment:", "Attachment"]
                where name.hasPrefix(prefix) {
                    name = String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                }
                let stem = (name as NSString).deletingPathExtension
                guard !stem.isEmpty, stem.contains(where: { $0 != "?" && $0 != " " }) else { continue }
                return name
            }
        }
        return nil
    }
}
