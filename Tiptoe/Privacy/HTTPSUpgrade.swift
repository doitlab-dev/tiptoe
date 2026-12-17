import Foundation

/// http → https 자동 전환 규칙.
@MainActor
enum HTTPSUpgrade {
    /// 사용자가 "HTTP로 계속"을 고른 호스트 (앱을 다시 켜면 초기화). 시크릿 탭은 따로 두고 세션이 끝나면 버린다.
    private static var allowedHTTPHosts: Set<String> = []
    private static var privateAllowedHTTPHosts: Set<String> = []

    static func allowHTTP(for host: String, isPrivate: Bool) {
        if isPrivate { privateAllowedHTTPHosts.insert(host.lowercased()) } else { allowedHTTPHosts.insert(host.lowercased()) }
    }

    static func clearPrivateSession() { privateAllowedHTTPHosts.removeAll() }

    /// https로 바꿔 열 주소. 바꾸지 않으면 nil.
    static func upgradedURL(for url: URL, isPrivate: Bool) -> URL? {
        guard url.scheme?.lowercased() == "http", let host = url.host()?.lowercased(),
              !(isPrivate ? privateAllowedHTTPHosts : allowedHTTPHosts).contains(host), !isLocal(host),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url
    }

    /// 내부망·로컬 주소는 HTTPS가 없는 게 보통이라 바꾸지 않는다.
    nonisolated static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || !host.contains(".") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return host.contains(":") } // IPv6 리터럴도 제외
        switch (parts[0], parts[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
