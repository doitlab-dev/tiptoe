import CoreData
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
        #if DEBUG
        NSLog("[LibraryStore] bookmarks=%d folders=%d shortcuts=%d history=%d", bookmarks.count, folders.count, shortcuts.count, history.count)
        #endif
        // iCloud 동기화: 다른 기기에서 바뀐 내용이 들어오면 다시 읽고, 같은 주소의 북마크·바로가기가 겹치면 하나만 남긴다
        // (두 기기에 같은 북마크가 있던 채로 동기화를 켜면 양쪽 것이 모두 들어온다).
        if AppDatabase.isSyncEnabled {
            remoteObserver = NotificationCenter.default.addObserver(forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LibraryStore.shared?.remoteChanged() }
            }
            removeDuplicates()
        }
    }

    @ObservationIgnored private var remoteObserver: NSObjectProtocol?
    @ObservationIgnored private var remoteReload: Task<Void, Never>?

    private func remoteChanged() {
        // 한꺼번에 여러 알림이 오므로 잠깐 모아서 한 번만.
        remoteReload?.cancel()
        remoteReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            self.reload()
            self.removeDuplicates()
        }
    }

    /// 주소가 같은 북마크(같은 폴더)·바로가기, 이름이 같은 폴더가 여러 개면 가장 먼저 만든 것만 남긴다.
    func removeDuplicates() {
        guard let context else { return }
        var removed = 0
        var seenFolders: [String: BookmarkFolder] = [:]
        var folderRemap: [UUID: UUID] = [:]
        // 같은 시각이면 id 순: 두 기기가 같은 쪽을 남기게(서로 다른 사본을 지워 둘 다 사라지지 않게).
        let older: (Date, UUID, Date, UUID) -> Bool = { $0 != $2 ? $0 < $2 : $1.uuidString < $3.uuidString }
        for folder in folders.sorted(by: { older($0.createdAt, $0.id, $1.createdAt, $1.id) }) {
            if let first = seenFolders[folder.name] {
                folderRemap[folder.id] = first.id
                context.delete(folder)
                removed += 1
            } else {
                seenFolders[folder.name] = folder
            }
        }
        for bookmark in bookmarks where bookmark.folderID.map({ folderRemap[$0] != nil }) == true {
            bookmark.folderID = bookmark.folderID.flatMap { folderRemap[$0] }
        }
        var seen = Set<String>()
        for bookmark in bookmarks.sorted(by: { older($0.createdAt, $0.id, $1.createdAt, $1.id) }) {
            // 같은 주소는 하나만(새 북마크 추가 때 `bookmark(for:)`와 같은 기준).
            let key = Self.normalized(bookmark.urlString)
            if !seen.insert(key).inserted { context.delete(bookmark); removed += 1 }
        }
        var seenShortcuts = Set<String>()
        for shortcut in shortcuts.sorted(by: { older($0.createdAt, $0.id, $1.createdAt, $1.id) }) {
            if !seenShortcuts.insert(Self.normalized(shortcut.urlString)).inserted { context.delete(shortcut); removed += 1 }
        }
        guard removed > 0 || !folderRemap.isEmpty else { return }
        save()
        reload()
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

    /// 폴더 안 북마크. 최상위(nil)에는 없는 폴더를 가리키는 북마크도 넣는다
    /// (iCloud에서 폴더가 먼저 지워지거나 중복 정리된 뒤 북마크가 늦게 오면 어디에도 안 보이게 되므로).
    func bookmarks(in folderID: UUID?) -> [Bookmark] {
        guard folderID == nil else { return bookmarks.filter { $0.folderID == folderID } }
        let folderIDs = Set(folders.map(\.id))
        return bookmarks.filter { $0.folderID == nil || !folderIDs.contains($0.folderID!) }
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
    func recordVisit(url rawURL: URL, title: String) {
        // 페이지가 나중에 붙인 추적 파라미터와 주소 속 사용자 정보(아이디·암호)는 기록에 남기지 않는다(12/10 보안 리포트 L6·L12).
        var url = TrackingParameters.shareable(rawURL)
        if url.user() != nil, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.user = nil
            parts.password = nil
            url = parts.url ?? url
        }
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
            if history.count > historyLimit {
                // 넘친 오래된 기록은 저장소에서도 지운다(예전엔 목록에서만 빼서 다시 읽을 때 되살아났다, 12/8 리뷰).
                for old in history[historyLimit...] { context.delete(old) }
                history.removeLast(history.count - historyLimit)
            }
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
        // 열린 탭 쪽의 "최근 닫은 탭"도 방문 기록이라 같이 지운다(TabStore가 듣는다).
        NotificationCenter.default.post(name: .tiptoeHistoryCleared, object: nil)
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
    /// 브라우저 공통 HTML 북마크 파일 가져오기. 수천 개를 넣어도 한 번만 저장·다시 읽는다
    /// (예전엔 북마크마다 저장하고 목록 전체를 다시 읽어서 수천 개면 몇 분 걸렸다, 12/1 리뷰).
    func importHTML(_ html: String) -> Int {
        let parsed = BookmarkHTML.parse(html)
        guard let context else { return 0 }
        var known = Set(bookmarks.map { Self.normalized($0.urlString) })
        var folderIDs: [String: UUID] = Dictionary(folders.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        var nextFolderOrder = (folders.map(\.order).max() ?? 0) + 1
        var nextOrder = (bookmarks.map(\.order).max() ?? 0) + 1
        var count = 0
        for item in parsed {
            guard let url = URL(string: item.url), known.insert(Self.normalized(url)).inserted else { continue }
            var folderID: UUID?
            if let name = item.folder {
                if let id = folderIDs[name] {
                    folderID = id
                } else {
                    let folder = BookmarkFolder(name: name)
                    folder.order = nextFolderOrder
                    nextFolderOrder += 1
                    context.insert(folder)
                    folderIDs[name] = folder.id
                    folderID = folder.id
                }
            }
            let bookmark = Bookmark(title: item.title.isEmpty ? (url.host() ?? url.absoluteString) : item.title,
                                    urlString: url.absoluteString, folderID: folderID, isFavorite: false)
            bookmark.order = nextOrder
            nextOrder += 1
            context.insert(bookmark)
            count += 1
        }
        if count > 0 {
            save()
            reload()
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

extension Notification.Name {
    /// 방문 기록을 지웠다(설정 > 데이터 관리, 보관함 등).
    static let tiptoeHistoryCleared = Notification.Name("tiptoeHistoryCleared")
}
