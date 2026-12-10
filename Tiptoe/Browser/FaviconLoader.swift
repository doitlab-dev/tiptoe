import UIKit
import WebKit

/// 페이지가 선언한 아이콘을 직접 받아온다.
/// 외부 파비콘 서비스(Google 등)를 쓰지 않는다 — 방문 사이트 목록이 제3자에게 새지 않게.
@MainActor
final class FaviconLoader {
    static let shared = FaviconLoader()

    /// 호스트별 메모리 캐시.
    private var cache: [String: UIImage] = [:]
    /// 시크릿 탭에서 받은 아이콘·실패 기록. 일반 탭과 섞지 않고 시크릿 세션이 끝나면 버린다.
    private var privateCache: [String: UIImage] = [:]
    private var privateMisses: Set<String> = []

    /// 시크릿 세션 번호: 세션이 끝난 뒤 늦게 도착한 아이콘이 다음 세션 캐시에 들어가지 않게.
    private var privateGeneration = 0

    func clearPrivateSession() {
        privateCache.removeAll()
        privateMisses.removeAll()
        privateGeneration += 1
    }

    /// 일반 탭에서 받은 아이콘만 디스크(Caches)에 저장한다. 시크릿 탭 아이콘은 메모리에만.
    private let directory: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private func fileURL(for host: String) -> URL? {
        let safe = host.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-"))) ?? host
        return directory?.appendingPathComponent(safe + ".png")
    }

    /// 디스크에 저장한 파비콘 용량(바이트).
    func diskUsage() -> Int {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// 방문 기록과 함께 지울 때 사용.
    func clearDiskCache() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cache.removeAll()
        misses.removeAll()
        diskMisses.removeAll()
        diskGeneration += 1
        UserDefaults.standard.removeObject(forKey: Self.missesKey)
    }
    /// 디스크를 지울 때마다 오르는 번호: 지우기 전에 시작한 받기가 끝나 다시 저장하지 않게(흔적 지우기 직후 부활, 12/8 리뷰).
    private var diskGeneration = 0
    /// 디스크에 없는 것으로 확인한 호스트(화면을 그릴 때마다 디스크를 다시 뒤지지 않게).
    private var diskMisses: Set<String> = []
    private var misses: Set<String> = []

    /// 쿠키·캐시를 공유하지 않는 별도 세션.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 8
        return URLSession(configuration: configuration)
    }()

    /// 페이지 안의 <link rel=icon> 후보를 모으는 스크립트.
    private static let script = """
    JSON.stringify(Array.from(document.querySelectorAll(
      'link[rel~="icon"], link[rel="apple-touch-icon"], link[rel="apple-touch-icon-precomposed"]'
    )).map(l => ({ href: l.href, rel: (l.getAttribute('rel') || '').toLowerCase(), sizes: l.getAttribute('sizes') || '', type: l.getAttribute('type') || '' })))
    """

    private struct Candidate: Decodable {
        let href: String
        let rel: String
        let sizes: String
        let type: String
    }

    /// 새 탭 "인기 사이트"는 앱에 넣어 둔 아이콘을 쓴다(목록을 열기만 해도 그 사이트들에 접속하지 않게).
    /// 개발할 때 각 사이트가 선언한 apple-touch-icon을 받아 `Assets.xcassets/SiteIcon-*`에 넣었다.
    private static let bundledIcons: [String: String] = [
        "naver.com": "SiteIcon-naver", "google.com": "SiteIcon-google", "youtube.com": "SiteIcon-youtube",
        "daum.net": "SiteIcon-daum", "x.com": "SiteIcon-x", "doitlab.dev": "SiteIcon-doitlab",
        "instagram.com": "SiteIcon-instagram", "github.com": "SiteIcon-github",
    ]

    static func bundledIcon(for host: String) -> UIImage? {
        var key = host.lowercased()
        for prefix in ["www.", "m."] where key.hasPrefix(prefix) { key.removeFirst(prefix.count) }
        return bundledIcons[key].flatMap { UIImage(named: $0) }
    }

    func cachedIcon(for url: URL?, isPrivate: Bool = false) -> UIImage? {
        guard let host = url?.host() else { return nil }
        if let bundled = Self.bundledIcon(for: host) { return bundled }
        // 시크릿 탭은 시크릿 세션에서 받은 아이콘만 쓴다(일반 방문 기록과 섞지 않음).
        if isPrivate { return privateCache[host] }
        if let hit = cache[host] { return hit }
        if diskMisses.contains(host) { return nil }
        if let file = fileURL(for: host), let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            cache[host] = image
            return image
        }
        diskMisses.insert(host)
        return nil
    }

    func icon(for webView: WKWebView, persist: Bool) async -> UIImage? {
        guard let pageURL = webView.url, let host = pageURL.host() else { return nil }
        let isPrivate = !persist
        let generation = privateGeneration
        let savedGeneration = diskGeneration
        if let hit = cachedIcon(for: pageURL, isPrivate: isPrivate) { return hit }
        if isPrivate ? privateMisses.contains(host) : misses.contains(host) { return nil }

        var urls = await declaredIconURLs(in: webView)
        if pageURL.scheme == "https", let fallback = URL(string: "/favicon.ico", relativeTo: pageURL)?.absoluteURL {
            urls.append(fallback)
        }

        for url in urls {
            if let image = await download(url) {
                if isPrivate {
                    guard generation == privateGeneration, webView.url?.host() == host else { return nil }
                    privateCache[host] = image
                    return image
                }
                // 받는 사이 다른 사이트로 갔거나 디스크를 지웠으면 저장하지 않는다(다른 사이트 아이콘이 붙거나 지운 흔적이 되살아나지 않게).
                guard webView.url?.host() == host, savedGeneration == diskGeneration else { return nil }
                cache[host] = image
                diskMisses.remove(host)
                if persist, let file = fileURL(for: host), let png = image.pngData() {
                    try? png.write(to: file, options: .atomic)
                }
                return image
            }
        }
        if isPrivate {
            if generation == privateGeneration { privateMisses.insert(host) }
        } else {
            misses.insert(host)
        }
        return nil
    }

    /// 바로가기로 직접 추가한 사이트처럼 아직 방문하지 않은 사이트의 아이콘을 받아 둔다.
    /// 페이지를 열지 않고 흔히 쓰는 위치(apple-touch-icon, favicon.ico)만 쿠키 없이 요청한다. 받으면 true.
    private static let missesKey = "favicon.siteIconMisses"

    func fetchSiteIcon(for siteURL: URL) async -> Bool {
        guard let host = siteURL.host(), siteURL.scheme == "https" || siteURL.scheme == "http" else { return false }
        if cachedIcon(for: siteURL) != nil { return true }
        // 차단 목록에 있는 호스트에는 요청하지 않는다. 못 찾은 사이트는 일주일 동안 다시 묻지 않는다(새 탭을 열 때마다 접속하지 않게).
        guard !misses.contains(host), !ContentBlocker.shared.isBlockedHost(host) else { return false }
        var recentMisses = UserDefaults.standard.dictionary(forKey: Self.missesKey) as? [String: Date] ?? [:]
        if let missed = recentMisses[host], Date().timeIntervalSince(missed) < 7 * 24 * 3600 { return false }
        let savedGeneration = diskGeneration
        for path in ["/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/favicon.ico"] {
            guard !Task.isCancelled else { return false }
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.port = siteURL.port
            components.path = path
            guard let url = components.url, let image = await download(url) else { continue }
            guard savedGeneration == diskGeneration else { return false }  // 받는 사이 흔적 지우기를 했으면 저장하지 않는다
            cache[host] = image
            diskMisses.remove(host)
            if let file = fileURL(for: host), let png = image.pngData() { try? png.write(to: file, options: .atomic) }
            return true
        }
        guard !Task.isCancelled, savedGeneration == diskGeneration else { return false }
        // 실패는 이 경로(바로가기 아이콘)에만 기록한다: 실제로 방문하면 페이지가 알려 주는 아이콘(<link rel=icon>)은 받게(12/8 리뷰).
        // 기다리는 사이 다른 바로가기가 남긴 기록을 덮지 않게 다시 읽는다.
        recentMisses = UserDefaults.standard.dictionary(forKey: Self.missesKey) as? [String: Date] ?? [:]
        recentMisses = recentMisses.filter { Date().timeIntervalSince($0.value) < 7 * 24 * 3600 }
        recentMisses[host] = Date()
        UserDefaults.standard.set(recentMisses, forKey: Self.missesKey)
        return false
    }

    private func declaredIconURLs(in webView: WKWebView) async -> [URL] {
        guard let json = try? await webView.evaluateJavaScript(Self.script) as? String,
              let data = json.data(using: .utf8),
              let candidates = try? JSONDecoder().decode([Candidate].self, from: data) else {
            return []
        }
        return candidates
            .filter { !$0.type.contains("svg") && !$0.href.lowercased().hasSuffix(".svg") }
            .sorted { score($0) > score($1) }
            .compactMap { URL(string: $0.href) }
            // https만 (앱 네트워크는 ATS로 http가 막힘), 차단 목록에 있는 주소(추적기 등)는 받지 않는다.
            .filter { $0.scheme == "https" && !ContentBlocker.shared.isBlockedHost($0.host() ?? "") }
    }

    /// 큰 아이콘 우선. apple-touch-icon은 보통 180px.
    private func score(_ candidate: Candidate) -> Int {
        let size = candidate.sizes
            .split(separator: " ")
            .compactMap { Int($0.split(separator: "x").first ?? "") }
            .max() ?? 0
        if candidate.rel.contains("apple-touch-icon") { return max(size, 180) }
        return size == 0 ? 16 : size
    }

    private func download(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count < 1_000_000 else {
            return nil
        }
        return UIImage(data: data)
    }
}
