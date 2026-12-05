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
        let pattern = #"<DL[^>]*>|</DL>|<H3[^>]*>(.*?)</H3>|<A\s[^>]*?HREF="([^"]*)"[^>]*>(.*?)</A>"#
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
            } else if match.range(at: 2).location != NSNotFound {
                let url = unescape(ns.substring(with: match.range(at: 2)))
                let title = unescape(ns.substring(with: match.range(at: 3)))
                let path = stack.filter { !$0.isEmpty }
                items.append(Item(title: title, url: url, folder: path.isEmpty ? nil : path.joined(separator: " / ")))
            }
        }
        return items.filter { $0.url.hasPrefix("http://") || $0.url.hasPrefix("https://") }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
