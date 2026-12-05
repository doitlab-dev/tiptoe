import Foundation
import Observation
import SwiftData

/// 북마크·폴더·방문 기록을 다룬다. 화면은 이 객체의 값만 읽는다.
@MainActor
@Observable
final class LibraryStore {
    /// 탭(BrowserTab)에서 방문 기록을 남길 때 쓰는 공유 인스턴스. 앱 시작 때 설정된다.
    static var shared: LibraryStore?

    private(set) var bookmarks: [Bookmark] = []
    private(set) var folders: [BookmarkFolder] = []
    /// 최근 방문 순 (최대 `historyLimit`개만 메모리에 둔다).
    private(set) var history: [HistoryEntry] = []
    /// 새 탭 바로가기 (순서대로).
    private(set) var shortcuts: [Shortcut] = []

    @ObservationIgnored private let context: ModelContext?
    @ObservationIgnored private let historyLimit = 2000

    init(container: ModelContainer?) {
        context = container?.mainContext
        reload()
        migrateFavoritesToShortcuts()
    }

    private func reload() {
        guard let context else { return }
        bookmarks = (try? context.fetch(FetchDescriptor<Bookmark>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))) ?? []
        folders = (try? context.fetch(FetchDescriptor<BookmarkFolder>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))) ?? []
        var descriptor = FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.visitedAt, order: .reverse)])
        descriptor.fetchLimit = historyLimit
        history = (try? context.fetch(descriptor)) ?? []
        shortcuts = (try? context.fetch(FetchDescriptor<Shortcut>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))) ?? []
    }

    private func save() {
        try? context?.save()
    }

    // MARK: - 북마크

    var favorites: [Bookmark] { bookmarks.filter(\.isFavorite) }

    var recentBookmarks: [Bookmark] {
        Array(bookmarks.sorted { $0.createdAt > $1.createdAt }.prefix(8))
    }

    func bookmarks(in folderID: UUID?) -> [Bookmark] {
        bookmarks.filter { $0.folderID == folderID }
    }

    func bookmark(for url: URL?) -> Bookmark? {
        guard let key = url.map(Self.normalized) else { return nil }
        return bookmarks.first { Self.normalized($0.urlString) == key }
    }

    @discardableResult
    func addBookmark(title: String, url: URL, folderID: UUID? = nil, isFavorite: Bool = false) -> Bookmark {
        if let existing = bookmark(for: url) { return existing }
        let bookmark = Bookmark(title: title.isEmpty ? (url.host() ?? url.absoluteString) : title,
                                urlString: url.absoluteString, folderID: folderID, isFavorite: isFavorite)
        bookmark.order = (bookmarks.map(\.order).max() ?? 0) + 1
        context?.insert(bookmark)
        save()
        reload()
        return bookmark
    }

    func update(_ bookmark: Bookmark, title: String? = nil, folderID: UUID?? = nil, isFavorite: Bool? = nil) {
        if let title { bookmark.title = title }
        if let folderID { bookmark.folderID = folderID }
        if let isFavorite { bookmark.isFavorite = isFavorite }
        save()
        reload()
    }

    func delete(_ bookmark: Bookmark) {
        context?.delete(bookmark)
        save()
        reload()
    }

    // MARK: - 폴더

    @discardableResult
    func addFolder(name: String) -> BookmarkFolder {
        let folder = BookmarkFolder(name: name)
        folder.order = (folders.map(\.order).max() ?? 0) + 1
        context?.insert(folder)
        save()
        reload()
        return folder
    }

    func rename(_ folder: BookmarkFolder, to name: String) {
        folder.name = name
        save()
        reload()
    }

    /// 폴더를 지우면 안의 북마크는 최상위로 옮긴다.
    func delete(_ folder: BookmarkFolder) {
        for bookmark in bookmarks where bookmark.folderID == folder.id { bookmark.folderID = nil }
        context?.delete(folder)
        save()
        reload()
    }

    func folder(_ id: UUID?) -> BookmarkFolder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    // MARK: - 새 탭 바로가기

    func hasShortcut(for url: URL) -> Bool {
        let key = Self.normalized(url)
        return shortcuts.contains { Self.normalized($0.urlString) == key }
    }

    func addShortcut(title: String, url: URL) {
        guard !hasShortcut(for: url) else { return }
        let name = title.trimmingCharacters(in: .whitespaces)
        let shortcut = Shortcut(title: name.isEmpty ? Self.siteName(for: url) : name, urlString: url.absoluteString)
        shortcut.order = (shortcuts.map(\.order).max() ?? 0) + 1
        context?.insert(shortcut)
        save()
        reload()
    }

    func rename(_ shortcut: Shortcut, to title: String) {
        let name = title.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        shortcut.title = name
        save()
        reload()
    }

    func delete(_ shortcut: Shortcut) {
        context?.delete(shortcut)
        save()
        reload()
    }

    /// 예전 새 탭은 즐겨찾기를 보여 줬다: 처음 한 번 바로가기로 옮겨 와서 새 탭이 비지 않게 한다.
    private func migrateFavoritesToShortcuts() {
        let key = "library.shortcutsMigratedFavorites"
        guard context != nil, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard shortcuts.isEmpty else { return }
        for bookmark in favorites {
            if let url = bookmark.url { addShortcut(title: bookmark.title, url: url) }
        }
    }

    /// 이름을 비워 두면 쓰는 기본 이름: www.를 뺀 호스트.
    static func siteName(for url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: - 기록

    /// 페이지를 다 불러왔을 때 호출. 같은 주소를 1분 안에 다시 열면 시각만 고친다.
    func recordVisit(url: URL, title: String) {
        guard let context, let scheme = url.scheme, scheme == "https" || scheme == "http",
              let host = url.host() else { return }
        let string = url.absoluteString
        if let last = history.first, last.urlString == string, Date().timeIntervalSince(last.visitedAt) < 60 {
            last.visitedAt = Date()
            if !title.isEmpty { last.title = title }
        } else {
            let entry = HistoryEntry(title: title.isEmpty ? host : title, urlString: string, host: host)
            context.insert(entry)
            history.insert(entry, at: 0)
            if history.count > historyLimit { history.removeLast(history.count - historyLimit) }
        }
        save()
    }

    func delete(_ entry: HistoryEntry) {
        context?.delete(entry)
        history.removeAll { $0.id == entry.id }
        save()
    }

    /// 주어진 시각 이후의 기록을 지운다. nil이면 전부.
    func clearHistory(since date: Date?) {
        guard let context else { return }
        if let date {
            try? context.delete(model: HistoryEntry.self, where: #Predicate { $0.visitedAt >= date })
        } else {
            try? context.delete(model: HistoryEntry.self)
        }
        save()
        reload()
    }

    /// 최근 방문 (같은 주소는 한 번만).
    func recentVisits(limit: Int) -> [HistoryEntry] {
        var seen = Set<String>()
        var result: [HistoryEntry] = []
        for entry in history where seen.insert(entry.urlString).inserted {
            result.append(entry)
            if result.count == limit { break }
        }
        return result
    }

    // MARK: - 검색

    func searchBookmarks(_ query: String) -> [Bookmark] {
        let needle = query.lowercased()
        return bookmarks.filter { $0.title.lowercased().contains(needle) || $0.urlString.lowercased().contains(needle) }
    }

    func searchHistory(_ query: String, limit: Int = 50) -> [HistoryEntry] {
        let needle = query.lowercased()
        var seen = Set<String>()
        return history.filter {
            ($0.title.lowercased().contains(needle) || $0.urlString.lowercased().contains(needle))
                && seen.insert($0.urlString).inserted
        }
        .prefix(limit)
        .map { $0 }
    }

    // MARK: - 가져오기·내보내기

    func exportHTML() -> String {
        BookmarkHTML.export(bookmarks: bookmarks, folders: folders)
    }

    /// 브라우저 공통 HTML 북마크 파일을 가져온다. 가져온 개수를 돌려준다.
    func importHTML(_ html: String) -> Int {
        let parsed = BookmarkHTML.parse(html)
        var folderIDs: [String: UUID] = [:]
        var count = 0
        for item in parsed {
            guard let url = URL(string: item.url), bookmark(for: url) == nil else { continue }
            var folderID: UUID?
            if let name = item.folder {
                if let id = folderIDs[name] ?? folders.first(where: { $0.name == name })?.id {
                    folderID = id
                } else {
                    folderID = addFolder(name: name).id
                }
                folderIDs[name] = folderID
            }
            addBookmark(title: item.title, url: url, folderID: folderID)
            count += 1
        }
        return count
    }

    private static func normalized(_ url: URL) -> String { normalized(url.absoluteString) }

    private static func normalized(_ string: String) -> String {
        var s = string.lowercased()
        if s.hasSuffix("/") { s.removeLast() }
        return s.replacingOccurrences(of: "://www.", with: "://")
    }

    #if DEBUG
    func seedDemo() {
        guard bookmarks.isEmpty else { return }
        let docs = addFolder(name: "개발 문서")
        let trip = addFolder(name: "여행")
        let items: [(String, String, UUID?, Bool)] = [
            ("Swift", "https://www.swift.org", docs.id, true),
            ("WebKit", "https://webkit.org", docs.id, true),
            ("Apple Developer", "https://developer.apple.com", docs.id, false),
            ("Wikipedia", "https://www.wikipedia.org", nil, true),
            ("OpenStreetMap", "https://www.openstreetmap.org", trip.id, true),
            ("DuckDuckGo", "https://duckduckgo.com", nil, true),
            ("Hacker News", "https://news.ycombinator.com", nil, false),
        ]
        for (title, url, folder, favorite) in items {
            addBookmark(title: title, url: URL(string: url)!, folderID: folder, isFavorite: favorite)
        }
        let visits = [("Bouldering - Wikipedia", "https://en.wikipedia.org/wiki/Bouldering"),
                      ("Swift Programming Language", "https://www.swift.org/"),
                      ("Hacker News", "https://news.ycombinator.com/")]
        for (title, url) in visits { recordVisit(url: URL(string: url)!, title: title) }
    }
    #endif
}
