import SwiftUI
import WebKit

/// 읽기 모드: 기사 본문만 뽑아 글꼴·여백을 정리해 보여 준다. 모두 기기 안에서 끝난다.
///
/// 본문 뽑기는 Mozilla Readability.js(Apache 2.0, Firefox 읽기 보기와 같은 코드)를 앱에 넣어 쓴다.
/// 페이지가 볼 수 없는 격리 공간에서 문서 사본을 읽는다. 보여 주는 화면은 JavaScript를 끈 별도 웹뷰라
/// 본문 HTML에 무엇이 섞여 와도 실행되지 않는다(Readability도 스크립트를 지운다).
struct ReaderArticle: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let byline: String?
    let siteName: String?
    let contentHTML: String
    let language: String?
    let pageURL: URL
}

@MainActor
enum ReaderMode {
    private static let world = WKContentWorld.world(name: "TiptoeReader")

    private static let readabilitySource: String? = {
        guard let url = Bundle.main.url(forResource: "Readability", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    /// 지금 페이지에서 본문을 뽑는다. 기사로 보기 어려운 페이지면 nil.
    static func extract(from webView: WKWebView) async -> ReaderArticle? {
        guard let source = readabilitySource, let pageURL = webView.url else { return nil }
        let body = source + """

        const article = new Readability(document.cloneNode(true), { charThreshold: 300 }).parse();
        if (!article || !article.content || (article.textContent || '').trim().length < 200) return null;
        // 본문 맨 앞 제목이 위에 따로 보여 주는 제목과 같으면 뺀다(빈 문서에서 다뤄 그림을 불러오지 않는다).
        const title = (article.title || document.title || '').trim();
        const holder = document.implementation.createHTMLDocument('').createElement('div');
        holder.innerHTML = article.content;
        // Readability는 정화기가 아니다: 주소를 바꾸거나 이동·외부 요청을 일으킬 수 있는 태그와 속성을 뺀다(12/17 리뷰).
        holder.querySelectorAll('base, meta, link, style, script, noscript, iframe, frame, object, embed, form, input, button, textarea, select').forEach((n) => n.remove());
        holder.querySelectorAll('*').forEach((n) => {
          for (const a of Array.from(n.attributes)) {
            if (/^on/i.test(a.name) || a.name === 'style' || a.name === 'srcdoc' || a.name === 'formaction') n.removeAttribute(a.name);
          }
        });
        const first = holder.querySelector('h1, h2');
        if (first && title && first.textContent.trim() === title) first.remove();
        return { title: title, byline: article.byline || '',
                 siteName: article.siteName || '', content: holder.innerHTML, lang: article.lang || document.documentElement.lang || '' };
        """
        guard let result = try? await webView.callAsyncJavaScript(body, contentWorld: world) as? [String: Any],
              let content = result["content"] as? String else { return nil }
        func text(_ key: String) -> String? {
            let value = (result[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }
        return ReaderArticle(title: text("title") ?? pageURL.host() ?? "", byline: text("byline"), siteName: text("siteName"),
                             contentHTML: content, language: text("lang"), pageURL: pageURL)
    }
}

// MARK: - 설정

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system, light, sepia, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "자동"
        case .light: "밝게"
        case .sepia: "세피아"
        case .dark: "어둡게"
        }
    }
    /// (바탕, 글자, 보조 글자, 링크)
    func colors(dark systemDark: Bool) -> (bg: String, fg: String, muted: String, link: String) {
        switch self {
        case .system: return systemDark ? ReaderTheme.dark.colors(dark: true) : ReaderTheme.light.colors(dark: false)
        case .light: return ("#ffffff", "#1c1c1e", "#6e6e73", "#7A4CC2")
        case .sepia: return ("#f6efe1", "#3b2f22", "#7d6b55", "#8a5a2b")
        case .dark: return ("#121214", "#e5e5ea", "#98989f", "#B794F6")
        }
    }
    var swatch: Color {
        switch self {
        case .system: Color(.systemBackground)
        case .light: .white
        case .sepia: Color(red: 0.965, green: 0.937, blue: 0.882)
        case .dark: Color(red: 0.07, green: 0.07, blue: 0.08)
        }
    }
}

enum ReaderSettingsKey {
    static let fontScale = "reader.fontScale"
    static let serif = "reader.serif"
    static let theme = "reader.theme"
}

// MARK: - 화면

struct ReaderView: View {
    let article: ReaderArticle
    let isPrivate: Bool
    /// 본문 안 링크를 눌렀을 때: 읽기 모드를 닫고 원래 탭에서 연다.
    let onOpenLink: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ReaderSettingsKey.fontScale) private var fontScale = 1.0
    @AppStorage(ReaderSettingsKey.serif) private var serif = false
    @AppStorage(ReaderSettingsKey.theme) private var theme: ReaderTheme = .system
    @State private var isShowingStyle = false

    private var isDark: Bool {
        theme == .dark || (theme == .system && colorScheme == .dark)
    }

    var body: some View {
        let colors = theme.colors(dark: colorScheme == .dark)
        ReaderWebView(html: html(colors: colors), baseURL: article.pageURL, isPrivate: isPrivate) { url in
            dismiss()
            onOpenLink(url)
        }
        .ignoresSafeArea(edges: .bottom)
        .background(Color(hex: colors.bg).ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 4) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("읽기 모드 닫기")
                Spacer()
                Text(article.siteName ?? article.pageURL.host() ?? "")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .opacity(0.7)
                Spacer()
                Button { isShowingStyle = true } label: {
                    Image(systemName: "textformat.size")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("글꼴과 배경")
                .popover(isPresented: $isShowingStyle) { stylePanel.presentationCompactAdaptation(.popover) }
            }
            .foregroundStyle(Color(hex: colors.fg))
            .padding(.horizontal, 6)
            .background(Color(hex: colors.bg).ignoresSafeArea(edges: .top))
        }
        .preferredColorScheme(theme == .system ? nil : (isDark ? .dark : .light))
    }

    private var stylePanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                Button { fontScale = max(0.8, fontScale - 0.1) } label: {
                    Text("가").font(.system(size: 15)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityLabel("글자 작게")
                Text("\(Int((fontScale * 100).rounded()))%")
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 60)
                Button { fontScale = min(2.0, fontScale + 0.1) } label: {
                    Text("가").font(.system(size: 22)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityLabel("글자 크게")
            }
            .foregroundStyle(.primary)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Picker("글꼴", selection: $serif) {
                Text("고딕").tag(false)
                Text("명조").tag(true)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                ForEach(ReaderTheme.allCases) { item in
                    Button { theme = item } label: {
                        VStack(spacing: 4) {
                            Circle()
                                .fill(item.swatch)
                                .overlay(Circle().strokeBorder(theme == item ? Color.tiptoeAccent : Color.secondary.opacity(0.3),
                                                               lineWidth: theme == item ? 2.5 : 1))
                                .overlay {
                                    if item == .system { Image(systemName: "circle.lefthalf.filled").font(.caption).foregroundStyle(.secondary) }
                                }
                                .frame(width: 36, height: 36)
                            Text(item.label).font(.caption2).foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(width: 280)
    }

    private func html(colors: (bg: String, fg: String, muted: String, link: String)) -> String {
        let fontFamily = serif
            ? "'Nanum Myeongjo', 'AppleMyungjo', 'Iowan Old Style', Georgia, serif"
            : "-apple-system, 'Apple SD Gothic Neo', system-ui, sans-serif"
        let meta = [article.byline, article.siteName].compactMap { $0 }.filter { !$0.isEmpty }
        let lang = article.language.map { " lang=\"\(Self.escape($0))\"" } ?? ""
        return """
        <!DOCTYPE html>
        <html\(lang)><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: data:; media-src https:; style-src 'unsafe-inline'; upgrade-insecure-requests">
        <meta name="referrer" content="no-referrer">
        <style>
          :root { color-scheme: \(isDark ? "dark" : "light"); }
          html { -webkit-text-size-adjust: none; }
          body { margin: 0; background: \(colors.bg); color: \(colors.fg);
                 font-family: \(fontFamily); font-size: \(Int(18 * fontScale))px; line-height: 1.7;
                 word-break: keep-all; overflow-wrap: anywhere; }
          #tt-reader { max-width: 680px; margin: 0 auto; padding: 12px 22px 80px; }
          #tt-reader main, #tt-reader article, #tt-reader section { margin: 0; padding: 0; }
          h1.tt-title { font-size: 1.55em; line-height: 1.3; margin: 0.3em 0 0.3em; }
          .tt-meta { color: \(colors.muted); font-size: 0.8em; margin-bottom: 1.6em; }
          a { color: \(colors.link); text-decoration: none; }
          img, video, figure, picture { max-width: 100%; height: auto; }
          img { border-radius: 8px; display: block; margin: 1em auto; }
          figure { margin: 1.2em 0; }
          figcaption { color: \(colors.muted); font-size: 0.8em; text-align: center; }
          pre, code { font-family: ui-monospace, Menlo, monospace; font-size: 0.85em; }
          pre { overflow-x: auto; padding: 12px; border-radius: 8px; background: rgba(127,127,127,0.12); }
          blockquote { margin: 1em 0; padding-left: 1em; border-left: 3px solid \(colors.muted); color: \(colors.muted); }
          table { border-collapse: collapse; display: block; overflow-x: auto; }
          td, th { border: 1px solid rgba(127,127,127,0.3); padding: 4px 8px; }
          h2, h3, h4 { line-height: 1.35; }
        </style></head>
        <body><div id="tt-reader">
        <h1 class="tt-title">\(Self.escape(article.title))</h1>
        \(meta.isEmpty ? "" : "<div class=\"tt-meta\">\(meta.map(Self.escape).joined(separator: " · "))</div>")
        \(article.contentHTML)
        </div></body></html>
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// 읽기 모드 본문을 그리는 웹뷰: JavaScript 끔, 일회용 저장소, 차단 규칙 적용, 링크는 밖(원래 탭)으로.
private struct ReaderWebView: UIViewRepresentable {
    let html: String
    let baseURL: URL
    let isPrivate: Bool
    let onOpenLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        ContentBlocker.shared.apply(to: configuration.userContentController, host: baseURL.host(), isPrivate: isPrivate)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsLinkPreview = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onOpenLink = onOpenLink
        context.coordinator.baseURL = baseURL
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html
        // 글꼴·배경을 바꿔 다시 그릴 때 읽던 위치를 비율로 지킨다.
        let scroll = webView.scrollView
        let ratio = scroll.contentSize.height > 0 ? scroll.contentOffset.y / scroll.contentSize.height : 0
        context.coordinator.pendingScrollRatio = ratio > 0 ? ratio : nil
        context.coordinator.allowsNextLoad = true
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedHTML: String?
        var pendingScrollRatio: CGFloat?
        var onOpenLink: ((URL) -> Void)?
        var baseURL: URL?
        /// 본문을 그리는 불러오기 한 번만 허용한다. 주소를 비교하면 #이 붙거나 끝 /가 붙는 주소에서 빈 화면이 됐다(12/17 리뷰).
        var allowsNextLoad = false

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if allowsNextLoad, action.navigationType == .other, action.targetFrame?.isMainFrame == true {
                allowsNextLoad = false
                decisionHandler(.allow)
                return
            }
            // 같은 문서 안 앵커(#…)는 그대로 둔다.
            if action.navigationType == .linkActivated, let url = action.request.url, let current = webView.url,
               url.fragment != nil, url.absoluteString.split(separator: "#").first == current.absoluteString.split(separator: "#").first {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, let url = action.request.url,
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                onOpenLink?(url)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let ratio = pendingScrollRatio else { return }
            pendingScrollRatio = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                let scroll = webView.scrollView
                scroll.contentOffset.y = min(ratio * scroll.contentSize.height,
                                             max(0, scroll.contentSize.height - scroll.bounds.height))
            }
        }
    }
}

private extension Color {
    init(hex: String) {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}
