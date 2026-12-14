import Foundation

/// 브라우저 공통 HTML 북마크 파일(Netscape 형식) 읽기·쓰기.
enum BookmarkHTML {
    struct Item {
        let title: String
        let url: String
        /// 바로 위 폴더 이름. 여러 단계면 "상위 / 하위".
        let folder: String?
    }

    static func export(bookmarks: [Bookmark], folders: [BookmarkFolder]) -> String {
        var lines = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Bookmarks</TITLE>",
            "<H1>Bookmarks</H1>",
            "<DL><p>",
        ]
        func line(_ b: Bookmark, indent: String) -> String {
            let date = Int(b.createdAt.timeIntervalSince1970)
            return "\(indent)<DT><A HREF=\"\(escape(b.urlString))\" ADD_DATE=\"\(date)\">\(escape(b.title))</A>"
        }
        for folder in folders {
            lines.append("    <DT><H3>\(escape(folder.name))</H3>")
            lines.append("    <DL><p>")
            for b in bookmarks where b.folderID == folder.id { lines.append(line(b, indent: "        ")) }
            lines.append("    </DL><p>")
        }
        let folderIDs = Set(folders.map(\.id))
        for b in bookmarks where b.folderID.map({ !folderIDs.contains($0) }) ?? true {
            lines.append(line(b, indent: "    "))
        }
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func parse(_ html: String) -> [Item] {
        // HREF는 큰따옴표·작은따옴표 모두(대소문자 구분 없음, L25). 너무 큰 입력은 받지 않는다(L24).
        guard html.utf8.count <= maxBytes else { return [] }
        let pattern = #"<DL[^>]*>|</DL>|<H3[^>]*>(.*?)</H3>|<A\s[^>]*?HREF=(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</A>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = html as NSString
        var stack: [String] = []
        var pendingFolder: String?
        var items: [Item] = []

        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: match.range)
            let upper = token.prefix(4).uppercased()
            if upper.hasPrefix("<DL") {
                stack.append(pendingFolder ?? "")
                pendingFolder = nil
            } else if upper.hasPrefix("</DL") {
                _ = stack.popLast()
            } else if upper.hasPrefix("<H3"), match.range(at: 1).location != NSNotFound {
                pendingFolder = unescape(ns.substring(with: match.range(at: 1)))
            } else if match.range(at: 2).location != NSNotFound || match.range(at: 3).location != NSNotFound {
                let urlRange = match.range(at: 2).location != NSNotFound ? match.range(at: 2) : match.range(at: 3)
                let url = unescape(ns.substring(with: urlRange))
                let title = unescape(ns.substring(with: match.range(at: 4)))
                let path = stack.filter { !$0.isEmpty }
                items.append(Item(title: title, url: url, folder: path.isEmpty ? nil : path.joined(separator: " / ")))
                if items.count >= maxItems { break }
            }
        }
        return items.filter { let lower = $0.url.lowercased(); return lower.hasPrefix("http://") || lower.hasPrefix("https://") }
    }

    /// 가져오기 상한: 파일 10MB, 북마크 2만 개(큰 파일로 앱이 멈추지 않게).
    static let maxBytes = 10 * 1024 * 1024
    static let maxItems = 20_000

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescape(_ s: String) -> String {
        decodeNumericEntities(s).replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// &#39; · &#x27; 같은 숫자 문자 참조를 글자로.
    private static func decodeNumericEntities(_ s: String) -> String {
        guard s.contains("&#"), let regex = try? NSRegularExpression(pattern: "&#([xX]?)([0-9A-Fa-f]{1,6});") else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let hex = !ns.substring(with: match.range(at: 1)).isEmpty
            let digits = ns.substring(with: match.range(at: 2))
            if let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(value) {
                result.unicodeScalars.append(scalar)
            } else {
                result += ns.substring(with: match.range)
            }
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}
