import Foundation
import SwiftData

/// 앱 전체가 함께 쓰는 SwiftData 저장소. 동기화는 아직 끈다(CloudKit은 나중에).
enum AppDatabase {
    static func makeContainer(inMemory: Bool = false) -> ModelContainer? {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        return try? ModelContainer(
            for: SavedTab.self, SavedTabGroup.self, Bookmark.self, BookmarkFolder.self, HistoryEntry.self, Shortcut.self,
            configurations: configuration
        )
    }
}
