import Foundation

/// 주소창 키워드 바로가기: `!n 날씨`처럼 치면 기본 검색엔진을 바꾸지 않고 그 검색엔진으로 바로 찾는다.
/// 직접 만든 키워드는 `%s`(검색어 자리)가 있으면 검색, 없으면 북마크처럼 그 주소를 연다(`!메일` → 메일 사이트).
/// 기기 안(UserDefaults)에만 저장한다.
struct SearchKeyword: Codable, Hashable, Identifiable {
    var keyword: String
    var name: String
    var template: String
    var id: String { keyword }

    /// 검색어 자리가 있으면 검색, 없으면 고정 주소(북마크).
    var isSearch: Bool { template.contains("%s") }
}

enum SearchKeywords {
    static let storageKey = "search.keywords"

    static let builtIn: [SearchKeyword] = [
        SearchKeyword(keyword: "g", name: "Google", template: "https://www.google.com/search?q=%s"),
        SearchKeyword(keyword: "n", name: "네이버", template: "https://search.naver.com/search.naver?query=%s"),
        SearchKeyword(keyword: "d", name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        SearchKeyword(keyword: "b", name: "Bing", template: "https://www.bing.com/search?q=%s"),
        SearchKeyword(keyword: "w", name: "위키백과", template: "https://ko.wikipedia.org/w/index.php?search=%s"),
        SearchKeyword(keyword: "y", name: "YouTube", template: "https://m.youtube.com/results?search_query=%s"),
    ]

    static var custom: [SearchKeyword] {
        get {
            guard let data = UserDefaults.standard.data(forKey: storageKey),
                  let list = try? JSONDecoder().decode([SearchKeyword].self, from: data) else { return [] }
            return list
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: storageKey)
        }
    }

    /// 키워드로 쓸 수 있는 글자: 공백·느낌표 없이 1~12자.
    static func isValidKeyword(_ text: String) -> Bool {
        let trimmed = normalized(text)
        return !trimmed.isEmpty && trimmed.count <= 12 && !trimmed.contains(" ") && !trimmed.contains("!")
    }

    /// 주소: https로 시작(http는 공유기 같은 내부망 주소만). 검색이면 %s 포함, 아니면 그 주소 그대로.
    /// 바깥 http 검색 주소는 검색어가 평문으로 흘러서 받지 않는다(12/17 리뷰, 검색엔진 직접 입력과 같은 기준).
    static func isValidTemplate(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed.replacingOccurrences(of: "%s", with: "q")),
              let scheme = url.scheme?.lowercased(), let host = url.host() else { return false }
        return scheme == "https" || (scheme == "http" && HTTPSUpgrade.isLocal(host))
    }

    static func normalized(_ keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespaces).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "!"))
    }

    /// 직접 만든 것이 먼저(같은 글자면 기본 키워드를 덮어쓴다).
    static func find(_ keyword: String) -> SearchKeyword? {
        let key = normalized(keyword)
        return custom.first { normalized($0.keyword) == key } ?? builtIn.first { $0.keyword == key }
    }

    /// `!키워드 검색어` 입력이면 열 주소. 키워드가 아니면 nil(평소처럼 주소·검색으로).
    static func resolve(_ text: String) -> URL? {
        guard text.hasPrefix("!") else { return nil }
        // 저장해 둔 키워드도 다시 검사한다(예전 버전·다른 경로로 들어온 주소).
        
        let parts = text.dropFirst().split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first, let keyword = find(String(first)), isValidTemplate(keyword.template) else { return nil }
        let query = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
        guard keyword.isSearch else { return URL(string: keyword.template) }
        if query.isEmpty {
            // 검색어 없이 키워드만: 그 사이트 첫 화면.
            guard let url = URL(string: keyword.template.replacingOccurrences(of: "%s", with: "")),
                  let scheme = url.scheme, let host = url.host() else { return nil }
            return URL(string: "\(scheme)://\(host)/")
        }
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "+", "=", "?", "#"])) ?? query
        return URL(string: keyword.template.replacingOccurrences(of: "%s", with: encoded))
    }
}
