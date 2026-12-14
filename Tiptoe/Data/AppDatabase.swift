import Foundation
import SwiftData

/// 앱 전체가 함께 쓰는 SwiftData 저장소.
///
/// 저장소를 둘로 나눈다(12/7, iCloud 동기화 1단계):
/// - 동기화(`synced.store`): 북마크·북마크 폴더·바로가기. 설정에서 iCloud 동기화를 켜면 사용자 iCloud(CloudKit 개인 DB)와 맞춘다.
/// - 이 기기만(`default.store`): 열린 탭·탭 그룹·방문 기록.
///
/// 예전 버전은 모두 `default.store` 하나에 있었다. 처음 한 번 북마크·폴더·바로가기를 새 저장소로 옮긴다(`migrateLegacyIfNeeded`).
/// CloudKit 규칙: 모든 속성 기본값, unique 없음, 관계 대신 id 참조(모델 파일 참고).
@MainActor
enum AppDatabase {
    static let cloudContainerID = "iCloud.dev.doitlab.tiptoe"

    /// iCloud 동기화를 켰는지(설정). 저장소는 앱을 켤 때 만들므로 바꾸면 다음 실행부터 적용된다.
    static var isSyncEnabled: Bool { isSyncEnabledAtLaunch }
    /// 앱을 켤 때의 값(저장소는 그때 만들어지므로 실행 중에 바꿔도 이 값으로 동작한다).
    static let isSyncEnabledAtLaunch = SettingsKey.bool(SettingsKey.iCloudSync, default: false)

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    private static var localURL: URL { folder.appending(path: "default.store") }
    private static var syncedURL: URL { folder.appending(path: "synced.store") }

    private static let localSchema = Schema([SavedTab.self, SavedTabGroup.self, HistoryEntry.self])
    private static let syncedSchema = Schema([Bookmark.self, BookmarkFolder.self, Shortcut.self])
    private static let fullSchema = Schema([SavedTab.self, SavedTabGroup.self, HistoryEntry.self, Bookmark.self, BookmarkFolder.self, Shortcut.self])

    static func makeContainer(inMemory: Bool = false) -> ModelContainer? {
        if inMemory {
            return try? ModelContainer(for: fullSchema, configurations: [
                ModelConfiguration("local", schema: localSchema, isStoredInMemoryOnly: true),
                ModelConfiguration("synced", schema: syncedSchema, isStoredInMemoryOnly: true),
            ])
        }
        // 1) 예전 저장소의 북마크·폴더·바로가기를 새 저장소에 먼저 옮겨 저장한다. 성공한 뒤에만 "옮김" 표시를 남긴다.
        //    (예전 파일을 탭·기록만 든 스키마로 다시 열면 북마크 표가 지워지므로, 옮기기가 끝나기 전에는 그렇게 열지 않는다.)
        guard migrateLegacyIfNeeded() else {
            // 옮기기에 실패하면 이번 실행은 예전 방식(파일 하나, 동기화 없음)으로 열어 데이터를 건드리지 않는다.
            return try? ModelContainer(for: fullSchema, configurations: [ModelConfiguration(url: localURL, cloudKitDatabase: .none)])
        }
        // 2) 동기화를 켰으면 CloudKit으로, 실패하면(iCloud 로그아웃·권한 문제 등) 로컬로 연다.
        let made = (isSyncEnabled ? container(cloudKit: .private(cloudContainerID)) : nil) ?? container(cloudKit: .none)
        excludeLocalStoreFromBackup()
        return made
    }

    /// 방문 기록·열린 탭이 든 "이 기기만" 저장소는 기기 백업(iCloud·Finder)에 넣지 않는다(12/10 보안 리포트 M12).
    /// 북마크(synced.store)는 백업에 남긴다.
    private static func excludeLocalStoreFromBackup() {
        for suffix in ["", "-wal", "-shm"] {
            var url = folder.appending(path: "default.store" + suffix)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    private static func container(cloudKit: ModelConfiguration.CloudKitDatabase) -> ModelContainer? {
        do {
            return try ModelContainer(for: fullSchema, configurations: [
                ModelConfiguration("local", schema: localSchema, url: localURL, cloudKitDatabase: .none),
                ModelConfiguration("synced", schema: syncedSchema, url: syncedURL, cloudKitDatabase: cloudKit),
            ])
        } catch {
            #if DEBUG
            NSLog("[AppDatabase] container failed: %@", String(describing: error))
            #endif
            return nil
        }
    }

    // MARK: - 예전 저장소에서 옮기기

    private struct LegacyData {
        var bookmarks: [(id: UUID, title: String, url: String, folderID: UUID?, isFavorite: Bool, order: Int, createdAt: Date)] = []
        var folders: [(id: UUID, name: String, order: Int, createdAt: Date)] = []
        var shortcuts: [(id: UUID, title: String, url: String, order: Int, createdAt: Date)] = []
    }

    /// 예전 저장소(`default.store`, 6개 엔티티)의 북마크·폴더·바로가기를 새 `synced.store`로 옮긴다.
    /// 성공(또는 옮길 것 없음)이면 true. 이미 옮긴 항목(같은 id)은 다시 넣지 않아, 중간에 앱이 꺼져도 다음 실행에서 이어 한다.
    private static func migrateLegacyIfNeeded() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: SettingsKey.storesSplit) { return true }
        guard FileManager.default.fileExists(atPath: localURL.path) else {
            defaults.set(true, forKey: SettingsKey.storesSplit)
            return true
        }
        guard let old = try? ModelContainer(for: fullSchema, configurations: [ModelConfiguration(url: localURL, cloudKitDatabase: .none)]) else {
            return false
        }
        let oldContext = ModelContext(old)
        var data = LegacyData()
        do {
            // 읽기에 실패하면 "옮길 것 없음"으로 보지 않고 이번엔 옮기지 않는다(다음 실행에서 다시).
            data.bookmarks = try oldContext.fetch(FetchDescriptor<Bookmark>()).map {
                ($0.id, $0.title, $0.urlString, $0.folderID, $0.isFavorite, $0.order, $0.createdAt)
            }
            data.folders = try oldContext.fetch(FetchDescriptor<BookmarkFolder>()).map { ($0.id, $0.name, $0.order, $0.createdAt) }
            data.shortcuts = try oldContext.fetch(FetchDescriptor<Shortcut>()).map { ($0.id, $0.title, $0.urlString, $0.order, $0.createdAt) }
        } catch {
            return false
        }
        #if DEBUG
        NSLog("[AppDatabase] legacy: %d bookmarks, %d folders, %d shortcuts", data.bookmarks.count, data.folders.count, data.shortcuts.count)
        #endif
        if !(data.bookmarks.isEmpty && data.folders.isEmpty && data.shortcuts.isEmpty) {
            // 새 저장소만 따로(동기화 없이) 열어 넣고 저장한다.
            guard let synced = try? ModelContainer(for: syncedSchema, configurations: [
                ModelConfiguration("synced", schema: syncedSchema, url: syncedURL, cloudKitDatabase: .none)
            ]) else { return false }
            let context = ModelContext(synced)
            guard insertMigrated(data, into: context) else { return false }
        }
        defaults.set(true, forKey: SettingsKey.storesSplit)
        return true
    }

    private static func insertMigrated(_ data: LegacyData, into context: ModelContext) -> Bool {
        let existingBookmarks = Set(((try? context.fetch(FetchDescriptor<Bookmark>())) ?? []).map(\.id))
        let existingFolders = Set(((try? context.fetch(FetchDescriptor<BookmarkFolder>())) ?? []).map(\.id))
        let existingShortcuts = Set(((try? context.fetch(FetchDescriptor<Shortcut>())) ?? []).map(\.id))
        for f in data.folders where !existingFolders.contains(f.id) {
            let folder = BookmarkFolder(name: f.name)
            folder.id = f.id; folder.order = f.order; folder.createdAt = f.createdAt
            context.insert(folder)
        }
        for b in data.bookmarks where !existingBookmarks.contains(b.id) {
            let bookmark = Bookmark(title: b.title, urlString: b.url, folderID: b.folderID, isFavorite: b.isFavorite)
            bookmark.id = b.id; bookmark.order = b.order; bookmark.createdAt = b.createdAt
            context.insert(bookmark)
        }
        for s in data.shortcuts where !existingShortcuts.contains(s.id) {
            let shortcut = Shortcut(title: s.title, urlString: s.url)
            shortcut.id = s.id; shortcut.order = s.order; shortcut.createdAt = s.createdAt
            context.insert(shortcut)
        }
        do {
            try context.save()
            return true
        } catch {
            return false
        }
    }
}
