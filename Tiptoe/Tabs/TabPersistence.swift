import Foundation
import SwiftData

// CloudKit 동기화를 나중에 켤 수 있도록: 모든 속성에 기본값, 고유값 제약 없음, 관계 없음(그룹은 id로 참조).

@Model
final class SavedTab {
    var id: UUID = UUID()
    var urlString: String?
    var title: String = ""
    var groupID: UUID?
    var order: Int = 0
    var lastActiveAt: Date = Date()
    var isSelected: Bool = false
    var isPinned: Bool = false
    /// WKWebView 뒤로/앞으로 기록. 기기 안에서만 의미가 있다(동기화 대상 아님).
    @Attribute(.externalStorage) var interactionState: Data?

    init() {}
}

@Model
final class SavedTabGroup {
    var id: UUID = UUID()
    var name: String = ""
    var colorRaw: String = GroupColor.purple.rawValue
    var order: Int = 0
    var isCollapsed: Bool = false
    /// 로그인 따로 쓰기: 그룹 전용 저장소 식별자(nil = 기본 저장소). 저장소는 기기 안에만 있다.
    var isolatedStoreID: UUID?

    init() {}
}

/// 일반 탭·그룹을 SwiftData에 저장하고 되살린다. 시크릿 탭은 저장하지 않는다.
@MainActor
final class TabPersistence {
    private let container: ModelContainer
    private let context: ModelContext

    init(container: ModelContainer) {
        self.container = container
        context = container.mainContext
        context.autosaveEnabled = false
    }

    struct Snapshot {
        var tabs: [SavedTab]
        var groups: [SavedTabGroup]
        /// 탭·그룹을 모두 읽었는지(읽기 실패를 빈 목록과 구별, 격리 저장소 정리 판단용).
        var isComplete = true
    }

    func load() -> Snapshot {
        let tabs = try? context.fetch(FetchDescriptor<SavedTab>(sortBy: [SortDescriptor(\.order)]))
        let groups = try? context.fetch(FetchDescriptor<SavedTabGroup>(sortBy: [SortDescriptor(\.order)]))
        return Snapshot(tabs: tabs ?? [], groups: groups ?? [], isComplete: tabs != nil && groups != nil)
    }

    /// 현재 상태를 그대로 반영한다: 있는 건 고치고, 없는 건 만들고, 사라진 건 지운다.
    /// 탭별로 마지막에 저장한 stateRevision.
    private var savedRevisions: [UUID: Int] = [:]

    /// - Parameter full: true면 모든 탭의 기록을 다시 읽는다 (앱이 내려갈 때: 스크롤 위치까지 최신으로).
    func save(tabs: [BrowserTab], groups: [TabGroup], selectedID: UUID?, full: Bool = false) {
        let existingTabs = (try? context.fetch(FetchDescriptor<SavedTab>())) ?? []
        var tabByID = Dictionary(existingTabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for (index, tab) in tabs.enumerated() where !tab.isPrivate {
            let saved = tabByID.removeValue(forKey: tab.id) ?? {
                let new = SavedTab()
                new.id = tab.id
                context.insert(new)
                return new
            }()
            saved.urlString = tab.url?.absoluteString
            saved.title = tab.title
            saved.groupID = tab.groupID
            saved.order = index
            saved.lastActiveAt = tab.lastActiveAt
            saved.isSelected = tab.id == selectedID
            saved.isPinned = tab.isPinned
            // interactionState는 탭마다 뒤로/앞으로 기록 전체를 직렬화한다: 바뀐 탭만.
            if full || saved.interactionState == nil || savedRevisions[tab.id] != tab.stateRevision {
                saved.interactionState = tab.interactionStateData
                savedRevisions[tab.id] = tab.stateRevision
            }
        }
        tabByID.values.forEach(context.delete)

        let existingGroups = (try? context.fetch(FetchDescriptor<SavedTabGroup>())) ?? []
        var groupByID = Dictionary(existingGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, group) in groups.enumerated() {
            let saved = groupByID.removeValue(forKey: group.id) ?? {
                let new = SavedTabGroup()
                new.id = group.id
                context.insert(new)
                return new
            }()
            saved.name = group.name
            saved.colorRaw = group.color.rawValue
            saved.order = index
            saved.isCollapsed = group.isCollapsed
            saved.isolatedStoreID = group.storeID
        }
        groupByID.values.forEach(context.delete)

        try? context.save()
    }
}

