import Foundation
import SwiftData

// CloudKit 규칙: 모든 속성 기본값, unique 없음, 관계 대신 id 참조.

@Model
final class Bookmark {
    var id: UUID = UUID()
    var title: String = ""
    var urlString: String = ""
    /// nil이면 폴더 없음(최상위).
    var folderID: UUID?
    /// 새 탭 페이지 즐겨찾기에 보일지.
    var isFavorite: Bool = false
    var order: Int = 0
    var createdAt: Date = Date()

    init(title: String, urlString: String, folderID: UUID? = nil, isFavorite: Bool = false) {
        self.title = title
        self.urlString = urlString
        self.folderID = folderID
        self.isFavorite = isFavorite
    }

    var url: URL? { URL(string: urlString) }
    var host: String? { url?.host() }
}

@Model
final class BookmarkFolder {
    var id: UUID = UUID()
    var name: String = ""
    var order: Int = 0
    var createdAt: Date = Date()

    init(name: String) {
        self.name = name
    }
}

/// 방문 기록. 기기 안에서만 쓴다(동기화 대상 아님). 시크릿 탭은 남기지 않는다.
@Model
final class HistoryEntry {
    var id: UUID = UUID()
    var title: String = ""
    var urlString: String = ""
    var host: String = ""
    var visitedAt: Date = Date()

    init(title: String, urlString: String, host: String) {
        self.title = title
        self.urlString = urlString
        self.host = host
    }

    var url: URL? { URL(string: urlString) }
}

/// 새 탭 페이지 바로가기. 북마크(즐겨찾기)와 따로 둔다: 새 탭의 "+"로 바로 등록(11/30 사용자 요청).
@Model
final class Shortcut {
    var id: UUID = UUID()
    var title: String = ""
    var urlString: String = ""
    var order: Int = 0
    var createdAt: Date = Date()

    init(title: String, urlString: String) {
        self.title = title
        self.urlString = urlString
    }

    var url: URL? { URL(string: urlString) }
    var host: String? { url?.host() }
}
