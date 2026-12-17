import Foundation

/// 주소창 입력을 열 URL로 바꾼다. 주소처럼 보이면 그대로 열고, 아니면 검색한다.
enum AddressResolver {
    @MainActor
    static func resolve(_ input: String) -> URL? {
        resolve(input, template: SearchEngine.current.template)
    }

    /// - Parameter template: 검색 주소 틀(검색어 자리 `%s`).
    static func resolve(_ input: String, template: String, allowsKeywords: Bool = true) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // `!n 날씨` 같은 키워드 바로가기.
        if allowsKeywords, let keyword = SearchKeywords.resolve(text) { return keyword }

        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return url
        }

        // 스킴 없이 입력한 주소는 http로 만들고 HTTPS 전환에 맡긴다: 공유기(192.168.x.x)·localhost는 http 그대로,
        // 그 밖은 https로 바꿔 열고 실패하면 "HTTP로 계속" 카드가 뜬다(예전엔 https를 바로 붙여 둘 다 안 됐다, 12/8 리뷰).
        if looksLikeHost(text), let url = URL(string: "http://" + text) {
            return url
        }

        let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "+", "=", "?"])) ?? text
        return URL(string: template.replacingOccurrences(of: "%s", with: query))
    }

    /// 저장할 주소(홈페이지·바로가기): 내부망이 아니면 https로. 이동할 때와 달리 HTTP 전환 카드를 거치지 않고
    /// 아이콘 받기(URLSession, ATS)에도 쓰이기 때문.
    @MainActor
    static func resolveForSaving(_ input: String, template: String = SearchEngine.current.template) -> URL? {
        // 저장할 주소(홈페이지·바로가기)에는 키워드를 풀지 않는다(검색 결과 주소가 저장되지 않게).
        guard let url = resolve(input, template: template, allowsKeywords: false) else { return nil }
        return HTTPSUpgrade.upgradedURL(for: url, isPrivate: false) ?? url
    }

    /// 공백이 없고, 점이 있거나 localhost면 주소로 본다.
    private static func looksLikeHost(_ text: String) -> Bool {
        guard !text.contains(" ") else { return false }
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        return host.contains(".") || host.hasPrefix("localhost")
    }
}
