import Foundation

/// 주소창 입력을 열 URL로 바꾼다. 주소처럼 보이면 그대로 열고, 아니면 검색한다.
enum AddressResolver {
    @MainActor
    static func resolve(_ input: String) -> URL? {
        resolve(input, searchURL: SearchEngine.current.searchURL)
    }

    static func resolve(_ input: String, searchURL: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return url
        }

        if looksLikeHost(text), let url = URL(string: "https://" + text) {
            return url
        }

        let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "+", "=", "?"])) ?? text
        return URL(string: searchURL + query)
    }

    /// 공백이 없고, 점이 있거나 localhost면 주소로 본다.
    private static func looksLikeHost(_ text: String) -> Bool {
        guard !text.contains(" ") else { return false }
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        return host.contains(".") || host.hasPrefix("localhost")
    }
}
