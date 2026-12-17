import Foundation
import Observation
import SwiftUI
import WebKit

/// 탭 그룹 (이름, 색상, 순서는 배열 순서, 접힘 상태).
struct TabGroup: Identifiable, Hashable {
    let id: UUID
    var name: String
    var color: GroupColor
    var isCollapsed: Bool
    /// 로그인 따로 쓰기: 이 그룹 탭이 쓰는 전용 저장소(`IsolatedStores`) 식별자. nil이면 기본 저장소.
    /// 그룹 id와 따로 둔다: 껐다 켜면 새 저장소를 받아 지우는 중인 옛 저장소와 섞이지 않는다(12/17 리뷰).
    var storeID: UUID?
    var isolatesData: Bool { storeID != nil }

    init(id: UUID = UUID(), name: String, color: GroupColor, isCollapsed: Bool = false, storeID: UUID? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.isCollapsed = isCollapsed
        self.storeID = storeID
    }
}

enum GroupColor: String, CaseIterable, Identifiable, Codable {
    case purple, green, orange, blue, pink, gray

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .green: Color(red: 0.10, green: 0.50, blue: 0.42)
        case .blue: Color(red: 0.04, green: 0.52, blue: 1.00)
        case .orange: Color(red: 0.76, green: 0.34, blue: 0.05)
        case .purple: Color(red: 0.48, green: 0.30, blue: 0.76)
        case .pink: Color(red: 0.80, green: 0.18, blue: 0.47)
        case .gray: Color(red: 0.54, green: 0.56, blue: 0.61)
        }
    }

    var label: String {
        switch self {
        case .green: "초록"
        case .blue: "파랑"
        case .orange: "주황"
        case .purple: "보라"
        case .pink: "분홍"
        case .gray: "회색"
        }
    }
}

/// 열린 탭과 그룹을 관리한다. 일반 탭과 시크릿 탭은 같은 배열에 두되 화면에서는 따로 보여준다.
@MainActor
@Observable
final class TabStore {
    private(set) var tabs: [BrowserTab] = []
    private(set) var groups: [TabGroup] = []
    private(set) var selectedID: UUID?

    @ObservationIgnored private let persistence: TabPersistence?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(persistence: TabPersistence? = nil) {
        self.persistence = persistence
        // 탭이 웹뷰를 만들 때 그룹의 격리 저장소를 묻는다(그룹 정보는 TabStore에만 있다).
        BrowserTab.isolatedStoreResolver = { [weak self] groupID in self?.isolatedStoreID(for: groupID) }
        if !restore() {
            newTab(url: Homepage.url)
        }
        historyObserver = NotificationCenter.default.addObserver(forName: .tiptoeHistoryCleared, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearRecentlyClosed() }
        }
    }

    @ObservationIgnored private var historyObserver: NSObjectProtocol?

    // MARK: - 저장·복원

    /// 저장된 탭이 있으면 되살리고 true. 선택된 탭만 바로 불러온다.
    private func restore() -> Bool {
        // 보관한 그룹은 열린 탭이 없어도 읽는다(격리 저장소 정리가 보관 그룹 저장소를 지우지 않게, 12/17 리뷰).
        loadArchivedGroups()
        guard let snapshot = persistence?.load() else { return false }
        storeListTrusted = snapshot.isComplete && archiveLoadedCleanly
        guard !snapshot.tabs.isEmpty else { return false }
        groups = snapshot.groups.map {
            TabGroup(id: $0.id, name: $0.name, color: GroupColor(rawValue: $0.colorRaw) ?? .green, isCollapsed: $0.isCollapsed,
                     storeID: $0.isolatedStoreID)
        }
        let groupIDs = Set(groups.map(\.id))
        for saved in snapshot.tabs {
            let groupID = saved.groupID.flatMap { groupIDs.contains($0) ? $0 : nil }
            let tab = BrowserTab.restored(
                id: saved.id,
                // 받은 문서는 앱 업데이트로 바뀐 앱 폴더 경로에 맞춰 고친다.
                url: saved.urlString.flatMap(URL.init(string:)).map(OpenedFiles.relocated),
                title: saved.title,
                groupID: groupID,
                lastActiveAt: saved.lastActiveAt,
                interactionState: saved.interactionState
            )
            tab.isPinned = saved.isPinned
            attachHandlers(to: tab)
            tabs.append(tab)
        }
        let selected = snapshot.tabs.first(where: \.isSelected).flatMap { s in tabs.first { $0.id == s.id } } ?? tabs.last
        if let selected {
            selectedID = selected.id
            // 다시 열자마자 보는 탭이니 "오래 안 본 탭"으로 치지 않는다.
            selected.lastActiveAt = Date()
            selected.activateIfNeeded()
        }
        return true
    }

    /// 변경을 모아서 잠시 뒤 한 번에 저장한다.
    func scheduleSave() {
        normalizePinnedOrder()
        guard persistence != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// 앱이 백그라운드로 갈 때 바로 저장.
    func saveNow(full: Bool = false) {
        saveTask?.cancel()
        persistence?.save(tabs: tabs, groups: groups, selectedID: selectedID, full: full)
    }

    /// 화면에 시크릿 내용이 보이는 중(시크릿 탭, 또는 탭 화면의 시크릿 목록). 앱을 내릴 때 가림막을 씌운다.
    var isShowingPrivateContent = false

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedID }
    }

    func tabs(isPrivate: Bool) -> [BrowserTab] {
        tabs.filter { $0.isPrivate == isPrivate }
    }

    /// 그룹 안의 탭. groupID가 nil이면 "그룹 없음".
    func tabs(in groupID: UUID?, isPrivate: Bool = false) -> [BrowserTab] {
        tabs.filter { $0.isPrivate == isPrivate && $0.groupID == groupID }
    }

    // MARK: - 탭

    @discardableResult
    func newTab(url: URL? = nil, groupID: UUID? = nil, isPrivate: Bool = false, select: Bool = true, exact: Bool = false) -> BrowserTab {
        let tab = BrowserTab(isPrivate: isPrivate, groupID: groupID)
        // 새 탭은 맨 끝에(그룹 안이면 그 그룹의 끝). Safari·Chrome과 같게, 보던 탭 뒤에 끼지 않게(12/17 사용자).
        // 링크로 여는 탭(새 창·뒤에서 새 탭)은 다른 길로 보던 탭 바로 뒤에 들어간다.
        let lastInSection = tabs.last { $0.isPrivate == isPrivate && (isPrivate || groupID == nil || $0.groupID == groupID) }
        insert(tab, after: groupID != nil ? lastInSection : tabs.last, select: select)
        if let url { tab.load(url, exact: exact) } else if !isPrivate, let home = Homepage.urlForNewTab { tab.load(home) }
        return tab
    }

    /// 같은 모드(일반/시크릿) 안에서 앞뒤 탭. offset +1 = 다음, -1 = 이전.
    func adjacentTab(to tab: BrowserTab, offset: Int) -> BrowserTab? {
        let list = tabs(isPrivate: tab.isPrivate)
        guard let index = list.firstIndex(where: { $0.id == tab.id }) else { return nil }
        let target = index + offset
        return list.indices.contains(target) ? list[target] : nil
    }

    func select(_ tab: BrowserTab) {
        // 이미 닫힌 탭(예: 닫은 뒤 남은 "보기" 안내)을 고르면 화면이 비므로 무시한다.
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        let previous = selectedTab
        selectedID = tab.id
        tab.lastActiveAt = Date()
        tab.activateIfNeeded()

        // "시크릿 모드 나갈 때 탭 닫기"
        if previous?.isPrivate == true, !tab.isPrivate, SettingsKey.bool(SettingsKey.closePrivateTabsOnExit, default: false) {
            for privateTab in tabs where privateTab.isPrivate { close(privateTab) }
        }
        scheduleSave()
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.shutDown()
        tabs.remove(at: index)

        // 마지막 시크릿 탭이면 시크릿 저장소를 바로 비운다.
        if tab.isPrivate && !tabs.contains(where: \.isPrivate) {
            BrowserTab.endPrivateSession()
        }

        defer { scheduleSave() }
        // 시크릿 탭을 보는 중에 마지막 일반 탭을 닫아도 일반 탭이 하나는 남게 한다(iPad 사이드바가 비던 것, 12/8 리뷰).
        if !tab.isPrivate, selectedID != tab.id, !tabs.contains(where: { !$0.isPrivate }) {
            insert(BrowserTab(), after: nil, select: false)
        }
        // 페이지가 연 새 창을 닫으면 그 창을 연 탭으로 돌아간다(옆 탭으로 튀지 않게).
        if selectedID == tab.id, tab.wasOpenedByPage, let opener = tab.openerTab,
           tabs.contains(where: { $0.id == opener.id }) {
            select(opener)
            return
        }
        if selectedID == tab.id {
            // 같은 모드(일반/시크릿)에서 가장 가까운 탭을 고른다.
            let sameMode = tabs.enumerated().filter { $0.element.isPrivate == tab.isPrivate }
            let next = sameMode.min { abs($0.offset - index) < abs($1.offset - index) }?.element
            if let next {
                select(next)
            } else if !tab.isPrivate {
                newTab(url: Homepage.url)
            } else if let normal = tabs.last(where: { !$0.isPrivate }) {
                select(normal)
            } else {
                newTab()
            }
        }
    }

    /// 흔적 지우기: 일반·시크릿 탭을 모두 닫고(실행 취소 없음) 빈 새 탭 하나만 남긴다. 그룹은 남긴다.
    func closeAllForErase() {
        clearUndo()
        // 보관한 그룹도 탭처럼 지운다(북마크·바로가기는 남긴다).
        archivedGroups.removeAll()
        try? FileManager.default.removeItem(at: Self.archiveURL)
        for tab in tabs { tab.shutDown() }
        let hadPrivate = tabs.contains(where: \.isPrivate)
        tabs.removeAll()
        if hadPrivate { BrowserTab.endPrivateSession() }
        // 빈 새 탭만 둔다(홈페이지를 바로 불러오면 지우는 도중에 쿠키·기록이 다시 생긴다).
        insert(BrowserTab(), after: nil, select: true)
        saveNow(full: true)
    }

    func move(_ tab: BrowserTab, to groupID: UUID?) {
        tab.groupID = groupID
        reconcileDataStores()
        scheduleSave()
    }

    func tab(id: UUID) -> BrowserTab? {
        tabs.first { $0.id == id }
    }

    /// 드래그 앤 드롭: 탭을 다른 탭 앞으로 옮기고, 그 탭의 그룹으로 들어간다.
    @discardableResult
    /// - Parameter keepGroup: 그룹이 섞여 보이는 화면(카드형 "전체")에서 순서만 바꿀 때. 끈 탭의 그룹을 그대로 둔다.
    func moveTab(id: UUID, before targetID: UUID, keepGroup: Bool = false) -> Bool {
        guard id != targetID,
              let from = tabs.firstIndex(where: { $0.id == id }),
              let target = tab(id: targetID),
              tabs[from].isPrivate == target.isPrivate else { return false }
        let movingForward = from < (tabs.firstIndex(where: { $0.id == targetID }) ?? 0)
        let moving = tabs.remove(at: from)
        if !keepGroup { moving.groupID = target.groupID }
        let targetIndex = tabs.firstIndex(where: { $0.id == targetID }) ?? tabs.count
        // 뒤쪽 탭 위에 놓으면 그 뒤로(앞으로 옮길 때만 그 앞). 예전엔 늘 "앞"이라 바로 다음 자리·맨 끝으로 못 옮겼다(12/8 리뷰).
        tabs.insert(moving, at: movingForward ? min(targetIndex + 1, tabs.count) : targetIndex)
        if !keepGroup { reconcileDataStores() }
        scheduleSave()
        return true
    }

    /// 목록형에서 한 칸(그룹·시크릿 목록) 안의 순서를 바꾼다. 그 칸의 탭들이 차지하던 자리 안에서만 섞는다(다른 그룹 순서는 그대로).
    func reorder(_ ids: [UUID], from source: IndexSet, to destination: Int) {
        var order = ids
        order.move(fromOffsets: source, toOffset: destination)
        let members = Set(ids)
        let slots = tabs.indices.filter { members.contains(tabs[$0].id) }
        guard slots.count == order.count else { return }
        var byID: [UUID: BrowserTab] = [:]
        for tab in tabs where members.contains(tab.id) { byID[tab.id] = tab }
        for (slot, id) in zip(slots, order) {
            guard let tab = byID[id] else { return }
            tabs[slot] = tab
        }
        scheduleSave()
    }

    /// 같은 그룹(시크릿은 시크릿끼리) 안에서 옆 탭과 자리를 바꾼다(탭 메뉴의 앞으로·뒤로 옮기기).
    /// 끌어서 놓기를 모르거나 잘 안 될 때도 순서를 바꿀 수 있게(12/14 사용자 보고: 드래그가 안 됨).
    func neighborInGroup(of tab: BrowserTab, offset: Int) -> BrowserTab? {
        let list = tabs.filter { $0.isPrivate == tab.isPrivate && (tab.isPrivate || $0.groupID == tab.groupID) }
        guard let index = list.firstIndex(where: { $0.id == tab.id }), list.indices.contains(index + offset) else { return nil }
        return list[index + offset]
    }

    @discardableResult
    func moveTabWithinGroup(id: UUID, offset: Int) -> Bool {
        guard let tab = tab(id: id), let neighbor = neighborInGroup(of: tab, offset: offset),
              let a = tabs.firstIndex(where: { $0.id == tab.id }),
              let b = tabs.firstIndex(where: { $0.id == neighbor.id }) else { return false }
        tabs.swapAt(a, b)
        scheduleSave()
        return true
    }

    /// 드래그 앤 드롭: 탭을 그룹(nil = 그룹 없음)의 맨 뒤로 옮긴다.
    @discardableResult
    func moveTab(id: UUID, toGroup groupID: UUID?) -> Bool {
        guard let from = tabs.firstIndex(where: { $0.id == id }), !tabs[from].isPrivate else { return false }
        let moving = tabs.remove(at: from)
        moving.groupID = groupID
        let lastInGroup = tabs.lastIndex { !$0.isPrivate && $0.groupID == groupID }
        tabs.insert(moving, at: lastInGroup.map { $0 + 1 } ?? tabs.count)
        reconcileDataStores()
        scheduleSave()
        return true
    }

    private func attachHandlers(to tab: BrowserTab) {
        tab.onRequestNewTab = { [weak self] configuration, opener in
            guard let self else { return nil }
            // 페이지가 연 새 창은 같은 그룹, 같은 모드로.
            let child = BrowserTab(isPrivate: opener.isPrivate, groupID: opener.groupID, configuration: configuration)
            child.wasOpenedByPage = true
            child.openerTab = opener
            // 창을 연 순간의 누름만 넘긴다(부모의 나중 누름을 빌리지 않게). 부모 쪽 기록은 여기서 쓴 것으로 친다.
            child.inheritedTapAt = opener.lastUserTapAt
            opener.lastUserTapAt = nil
            self.insert(child, after: opener, select: false)
            // 링크를 누른 터치가 끝난 뒤에 탭을 바꾼다 (터치 도중 화면 교체 크래시 방지).
            let openerID = opener.id
            Task { @MainActor [weak self, weak child] in
                try? await Task.sleep(for: .milliseconds(350))
                // 그사이 사용자가 다른 탭으로 옮겼으면 새 창으로 끌어오지 않는다.
                // 열자마자 다운로드가 된 빈 창이면 넘어가지 않는다(곧 닫힌다).
                guard let self, let child, self.selectedID == openerID, !child.becameDownload,
                      self.tabs.contains(where: { $0.id == child.id }) else { return }
                self.select(child)
            }
            return child.webView
        }
        tab.onOpenLinkInBackground = { [weak self, weak tab] url, inPrivate in
            guard let self, let tab else { return }
            // 일반 탭은 같은 그룹, 바로 뒤에. 시크릿으로 열면 시크릿 목록 끝에.
            let toPrivate = inPrivate || tab.isPrivate
            let child = BrowserTab(isPrivate: toPrivate, groupID: toPrivate == tab.isPrivate ? tab.groupID : nil)
            self.insert(child, after: toPrivate == tab.isPrivate ? tab : nil, select: false)
            child.load(url)
            self.offerNotice(inPrivate && !tab.isPrivate ? "시크릿 탭에서 열었어요" : "새 탭에서 열었어요", actionTitle: "보기") { [weak self, weak child] in
                guard let self, let child else { return }
                self.select(child)
            }
        }
        tab.onRequestClose = { [weak self] closing in
            // 터치·스크립트 처리 도중에 웹뷰를 떼지 않게 잠깐 뒤에 닫는다.
            Task { @MainActor [weak self, weak closing] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, let closing else { return }
                self.close(closing)
            }
        }
        if !tab.isPrivate {
            tab.onStateChange = { [weak self] in self?.scheduleSave() }
        }
    }

    private func insert(_ tab: BrowserTab, after anchor: BrowserTab?, select shouldSelect: Bool) {
        attachHandlers(to: tab)
        if let anchor, let index = tabs.firstIndex(where: { $0.id == anchor.id }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        if shouldSelect { select(tab) } else { scheduleSave() }
    }

    // MARK: - 실행 취소

    struct UndoOffer: Equatable {
        let id = UUID()
        let message: String
        /// 알약 오른쪽 버튼 글자. nil이면 버튼 없이 안내만.
        var actionTitle: String? = UndoOffer.undoTitle
        static let undoTitle = "실행 취소"
    }

    /// 화면 아래에 잠깐 보이는 "실행 취소" 안내.
    private(set) var undoOffer: UndoOffer?
    /// 위젯·단축어로 새 탭을 열었을 때 주소창에 바로 입력할 수 있게(지금 보이는 브라우저 화면이 받아 처리하고 끈다).
    var wantsAddressFocus = false
    @ObservationIgnored private var undoAction: (() -> Void)?
    @ObservationIgnored private var undoTimeout: Task<Void, Never>?

    func offerUndo(_ message: String, actionTitle: String? = UndoOffer.undoTitle, action: @escaping () -> Void) {
        undoAction = action
        undoOffer = UndoOffer(message: message, actionTitle: actionTitle)
        undoTimeout?.cancel()
        undoTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.clearUndo()
        }
    }

    /// 안내 알림(다운로드 완료 등). 방금 닫은 탭의 "실행 취소"가 떠 있으면 그 기회를 빼앗지 않는다.
    func offerNotice(_ message: String, actionTitle: String? = nil, action: @escaping () -> Void = {}) {
        if let current = undoOffer, current.actionTitle == UndoOffer.undoTitle { return }
        offerUndo(message, actionTitle: actionTitle, action: action)
    }

    func performUndo() {
        let action = undoAction
        clearUndo()
        action?()
    }

    func clearUndo() {
        undoTimeout?.cancel()
        undoOffer = nil
        undoAction = nil
    }

    /// 닫은 탭을 되살리기 위한 기록 (시크릿 탭은 남기지 않는다).
    struct ClosedTab: Identifiable {
        let id: UUID
        let url: URL?
        let title: String
        let groupID: UUID?
        let lastActiveAt: Date
        let state: Data?
        let index: Int
        var isPinned = false
        var closedAt = Date()
    }

    /// 최근 닫은 일반 탭(최근 것이 앞). 5초 "실행 취소"를 놓쳐도 탭 화면 메뉴에서 되살린다.
    /// 앱을 끄면 사라진다(기기 안 메모리에만, 기록처럼 남기지 않음). 25개까지.
    private(set) var recentlyClosed: [ClosedTab] = []

    /// 흔적 지우기: 최근 닫은 탭 목록도 방문 기록처럼 지운다.
    func clearRecentlyClosed() {
        recentlyClosed.removeAll()
    }

    func reopenClosed(_ id: UUID) {
        guard let item = recentlyClosed.first(where: { $0.id == id }) else { return }
        recentlyClosed.removeAll { $0.id == id }
        reopen([item], reselect: item.id)
    }

    /// 탭을 닫고 "실행 취소"를 제안한다.
    func closeWithUndo(_ targets: [BrowserTab], message: String? = nil) {
        let closed = targets.compactMap { tab -> ClosedTab? in
            guard !tab.isPrivate, let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return nil }
            return ClosedTab(id: tab.id, url: tab.url, title: tab.title, groupID: tab.groupID,
                             lastActiveAt: tab.lastActiveAt, state: tab.interactionStateData, index: index,
                             isPinned: tab.isPinned)
        }
        let previousSelection = selectedID
        let existingIDs = Set(tabs.map(\.id))
        // 여러 탭을 닫을 때 보고 있던 탭을 먼저 닫으면 다음 탭을 고르고, 그것도 닫히면 또 고르며
        // 안 열었던 탭의 웹뷰가 줄줄이 만들어졌다(12/8 리뷰). 지금 보는 탭을 닫으면 맨 나중에 닫는다.
        let ordered = targets.filter { $0.id != selectedID } + targets.filter { $0.id == selectedID }
        for tab in ordered { close(tab) }
        guard !closed.isEmpty else { return }
        recentlyClosed.insert(contentsOf: closed.reversed(), at: 0)
        if recentlyClosed.count > 25 { recentlyClosed.removeLast(recentlyClosed.count - 25) }
        // 마지막 탭을 닫아 빈 새 탭이 대신 생겼으면 기억해 둔다: 실행 취소하면 그 빈 탭을 치우고 닫은 탭을 다시 보여 준다.
        let reselect = closed.contains { $0.id == previousSelection } ? previousSelection : nil
        let autoCreated = selectedTab.flatMap { existingIDs.contains($0.id) ? nil : $0 }
        offerUndo(message ?? (closed.count == 1 ? "탭을 닫았어요" : "탭 \(closed.count)개를 닫았어요")) { [weak self, weak autoCreated] in
            self?.reopen(closed, reselect: reselect, replacing: autoCreated)
        }
    }

    private func reopen(_ closed: [ClosedTab], reselect: UUID? = nil, replacing autoCreated: BrowserTab? = nil) {
        let groupIDs = Set(groups.map(\.id))
        // 되살린 탭은 최근 닫은 목록에서 뺀다(실행 취소로 되살린 경우 포함). 이미 열려 있으면(두 번 되살리기) 건너뛴다.
        let reopening = Set(closed.map(\.id))
        recentlyClosed.removeAll { reopening.contains($0.id) }
        for item in closed.sorted(by: { $0.index < $1.index }) where tab(id: item.id) == nil {
            let tab = BrowserTab.restored(
                id: item.id, url: item.url, title: item.title,
                groupID: item.groupID.flatMap { groupIDs.contains($0) ? $0 : nil },
                lastActiveAt: item.lastActiveAt, interactionState: item.state
            )
            tab.isPinned = item.isPinned
            attachHandlers(to: tab)
            tabs.insert(tab, at: min(item.index, tabs.count))
        }
        if let reselect, let tab = tab(id: reselect) {
            select(tab)
            // 대신 생긴 빈 탭은 아직 아무 데도 안 갔으면(빈 화면이거나 홈페이지 그대로) 닫는다.
            if let autoCreated, !autoCreated.canGoBack, autoCreated.url == nil || autoCreated.url == Homepage.url,
               tabs.contains(where: { $0.id == autoCreated.id }) {
                close(autoCreated)
            }
        }
        scheduleSave()
    }

    // MARK: - 그룹

    @discardableResult
    func addGroup(name: String, color: GroupColor? = nil) -> TabGroup {
        let used = Set(groups.map(\.color))
        let color = color ?? GroupColor.allCases.first { !used.contains($0) } ?? .purple
        let group = TabGroup(name: name, color: color)
        groups.append(group)
        scheduleSave()
        return group
    }

    func rename(_ groupID: UUID, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].name = name
        scheduleSave()
    }

    func setColor(_ groupID: UUID, _ color: GroupColor) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].color = color
        scheduleSave()
    }

    func toggleCollapsed(_ groupID: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].isCollapsed.toggle()
        scheduleSave()
    }

    /// 그룹만 지우고 탭은 "그룹 없음"으로 옮긴다.
    func deleteGroup(_ groupID: UUID) {
        let storeID = group(groupID)?.storeID
        for tab in tabs where tab.groupID == groupID { tab.groupID = nil }
        groups.removeAll { $0.id == groupID }
        reconcileDataStores()
        // 그룹을 지우면 그 그룹의 로그인도 지운다(탭은 그룹 없음으로 옮겨 기본 저장소에서 다시 연다).
        if let storeID { removeStoreLater(storeID) }
        scheduleSave()
    }

    // MARK: - 그룹별 로그인 격리

    /// 이 그룹(일반 탭)이 쓸 격리 저장소 식별자. 격리하지 않으면 nil(기본 저장소).
    func isolatedStoreID(for groupID: UUID?) -> UUID? {
        group(groupID)?.storeID
    }

    /// 앱을 켤 때 저장된 탭·그룹·보관 그룹을 온전히 읽었는지. 못 읽었으면 "안 쓰는 저장소"를 가려낼 수 없어 정리하지 않는다.
    @ObservationIgnored private var storeListTrusted = false
    @ObservationIgnored private var archiveLoadedCleanly = true

    /// 더 쓰는 곳이 없으면 저장소를 지운다. 바로 지우면 막 내린 웹뷰가 아직 붙어 있어 실패하므로 잠시 뒤에.
    /// 그 사이 실행 취소 등으로 다시 쓰게 됐으면 지우지 않는다.
    private func removeStoreLater(_ storeID: UUID, after delay: Duration = .seconds(2)) {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !self.isStoreInUse(storeID) else { return }
            await IsolatedStores.remove(storeID)
        }
    }

    private func isStoreInUse(_ storeID: UUID) -> Bool {
        groups.contains { $0.storeID == storeID } || archivedGroups.contains { $0.storeID == storeID }
    }

    /// 로그인 따로 쓰기 켜기·끄기. 그룹 탭은 새 저장소로 다시 연다(로그인은 처음부터).
    /// 끄면 그 그룹의 로그인·사이트 데이터를 지운다.
    func setIsolation(_ groupID: UUID, _ on: Bool) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }), groups[index].isolatesData != on else { return }
        let old = groups[index].storeID
        // 켤 때마다 새 저장소(새 식별자): 끄고 바로 켜도 지우는 중인 옛 로그인과 섞이지 않는다.
        groups[index].storeID = on ? UUID() : nil
        reconcileDataStores()
        if let old { removeStoreLater(old) }
        scheduleSave()
    }

    /// 그룹의 로그인 정보만 지운다(격리는 유지). 열린 탭은 다시 불러온다.
    func clearIsolatedData(_ groupID: UUID) async {
        guard let storeID = isolatedStoreID(for: groupID) else { return }
        await IsolatedStores.clear(storeID)
        for tab in tabs where tab.groupID == groupID && tab.hasWebView { tab.reload() }
    }

    /// 탭이 쓰는 저장소가 그룹 설정과 다르면(격리 그룹으로 옮김·격리를 켜고 끔) 그 탭을 새 웹뷰로 바꾼다.
    /// 웹뷰의 저장소는 만든 뒤에 바꿀 수 없다. 아직 웹뷰가 없는 탭은 만들 때 맞춰진다.
    /// 다른 로그인으로 넘어가므로 뒤로/앞으로 기록과 탭 미리보기 그림은 넘기지 않는다(이전 계정 화면이 남지 않게, 12/17 리뷰).
    func reconcileDataStores() {
        var replaced = 0
        for index in tabs.indices {
            let tab = tabs[index]
            guard !tab.isPrivate, tab.hasWebView, !tab.isShutDown,
                  tab.activeStoreID != isolatedStoreID(for: tab.groupID) else { continue }
            TabSnapshots.remove(for: tab.id)
            let fresh = BrowserTab.restored(id: tab.id, url: tab.url, title: tab.title, groupID: tab.groupID,
                                            lastActiveAt: tab.lastActiveAt, interactionState: nil)
            fresh.isPinned = tab.isPinned
            attachHandlers(to: fresh)
            tabs[index] = fresh
            if selectedID == fresh.id {
                fresh.activateIfNeeded()
                // 같은 id로 바뀌어 화면이 바 여백을 다시 알려 주지 않는다: 이전 웹뷰 것을 그대로 받는다(12/17 리뷰).
                fresh.adoptInsets(from: tab)
            }
            tab.shutDown()
            replaced += 1
        }
        if replaced > 0 { offerNotice("로그인 저장소가 바뀌어 다시 불러왔어요") }
    }

    /// 앱을 켤 때: 어느 그룹도(보관한 그룹 포함) 쓰지 않는 격리 저장소를 지운다.
    func removeUnusedIsolatedStores() async {
        guard storeListTrusted else { return }
        var keep = Set(groups.compactMap(\.storeID))
        keep.formUnion(archivedGroups.compactMap(\.storeID))
        await IsolatedStores.removeUnused(keeping: keep)
    }

    /// 흔적 지우기 뒤: 지금 그룹이 쓰는 저장소는 남긴 사이트만 두고 비우고, 아무도 안 쓰는 저장소는 통째로 지운다.
    func eraseIsolatedStores(keeping keep: (String) -> Bool) async {
        let inUse = Set(groups.compactMap(\.storeID) + archivedGroups.compactMap(\.storeID))
        await IsolatedStores.eraseAll(inUse: inUse, keeping: keep)
    }

    /// 그룹과 그 안의 탭을 모두 닫는다 (실행 취소 가능).
    func closeGroup(_ groupID: UUID) {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else { return }
        let group = groups[groupIndex]
        let members = tabs.filter { $0.groupID == groupID }
        groups.remove(at: groupIndex)
        // 로그인 따로 쓰던 그룹: 실행 취소 시간이 지나도 다시 열리지 않았으면(보관도 아니면) 저장소를 지운다(12/17 리뷰).
        if let storeID = group.storeID { removeStoreLater(storeID, after: .seconds(8)) }
        clearUndo()
        closeWithUndo(members, message: "'\(group.name)' 그룹을 닫았어요")
        // 실행 취소하면 그룹부터 되살린다. (빈 그룹이면 그룹만)
        let reopenTabs = undoAction
        let restore: () -> Void = { [weak self] in
            guard let self else { return }
            self.groups.insert(group, at: min(groupIndex, self.groups.count))
            reopenTabs?()
            self.scheduleSave()
        }
        if undoOffer != nil {
            undoAction = restore
        } else {
            offerUndo("'\(group.name)' 그룹을 닫았어요", action: restore)
        }
        scheduleSave()
    }

    func group(_ id: UUID?) -> TabGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }

    // MARK: - 탭 고정

    /// 고정하면 같은 칸(그룹·그룹 없음, 시크릿은 시크릿끼리)의 맨 앞으로, 해제하면 고정 탭들 바로 뒤로.
    func setPinned(_ tab: BrowserTab, _ pinned: Bool) {
        guard tab.isPinned != pinned, let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.isPinned = pinned
        tabs.remove(at: from)
        let sameSection = { (other: BrowserTab) in other.isPrivate == tab.isPrivate && (tab.isPrivate || other.groupID == tab.groupID) }
        let firstUnpinned = tabs.firstIndex { sameSection($0) && !$0.isPinned }
        let lastOfSection = tabs.lastIndex(where: sameSection)
        let index = firstUnpinned ?? lastOfSection.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: min(index, tabs.count))
        scheduleSave()
    }

    /// 고정한 탭이 칸(그룹·그룹 없음·시크릿)마다 맨 앞에 오게 맞춘다. 끌기·그룹 이동 뒤에도 규칙이 유지되게(12/17 리뷰).
    /// 칸 안에서 차지하던 자리 안에서만 섞어 다른 칸의 순서는 건드리지 않는다.
    private func normalizePinnedOrder() {
        guard tabs.contains(where: \.isPinned) else { return }
        var sections: [String: [Int]] = [:]
        for (index, tab) in tabs.enumerated() {
            let key = tab.isPrivate ? "private" : (tab.groupID?.uuidString ?? "none")
            sections[key, default: []].append(index)
        }
        var result = tabs
        var changed = false
        for slots in sections.values {
            let members = slots.map { tabs[$0] }
            let ordered = members.filter(\.isPinned) + members.filter { !$0.isPinned }
            for (slot, tab) in zip(slots, ordered) where result[slot].id != tab.id {
                result[slot] = tab
                changed = true
            }
        }
        if changed { tabs = result }
    }

    /// 사용자가 탭 하나를 닫을 때(⌘W·iPad 사이드바·주소창 최근 탭). 고정한 탭은 닫지 않고 안내한다.
    func closeByUser(_ tab: BrowserTab) {
        if tab.isPinned {
            offerNotice("고정한 탭은 고정을 풀어야 닫을 수 있어요")
            return
        }
        closeWithUndo([tab])
    }

    // MARK: - 중복 탭

    /// 같은 주소가 두 번 이상 열린 일반 탭 중, 남길 하나(지금 보는 탭 > 고정 탭 > 최근에 본 탭)를 뺀 나머지.
    var duplicateTabs: [BrowserTab] {
        var byURL: [String: [BrowserTab]] = [:]
        for tab in tabs where !tab.isPrivate {
            guard let url = tab.url, url.scheme == "http" || url.scheme == "https" else { continue }
            // 같은 주소로 본다: 사이트 첫 화면의 끝 "/"만 무시한다(`/a`와 `/a/`, 질의 안의 "/"는 다른 주소로 둔다).
            var key = url.absoluteString
            if url.path() == "/", url.query() == nil, url.fragment() == nil, key.hasSuffix("/") { key.removeLast() }
            // 로그인을 따로 쓰는 그룹의 탭은 같은 주소라도 다른 계정이라 중복으로 치지 않는다(12/17 리뷰).
            if let storeID = isolatedStoreID(for: tab.groupID) { key = storeID.uuidString + "|" + key }
            byURL[key, default: []].append(tab)
        }
        return byURL.values.filter { $0.count > 1 }.flatMap { group -> [BrowserTab] in
            let keep = group.first { $0.id == selectedID } ?? group.first(where: \.isPinned) ?? group.max { $0.lastActiveAt < $1.lastActiveAt }
            return group.filter { $0.id != keep?.id && !$0.isPinned }
        }
    }

    func closeDuplicates() {
        let targets = duplicateTabs
        guard !targets.isEmpty else { return }
        closeWithUndo(targets, message: "중복 탭 \(targets.count)개를 닫았어요")
    }

    // MARK: - 그룹 보관

    /// 보관한 그룹: 탭을 닫아 두되 주소·제목은 남겨 나중에 그룹째 다시 연다. 기기 안 파일에만 저장(동기화 안 함).
    struct ArchivedGroup: Identifiable, Codable {
        struct Item: Codable { let url: URL; let title: String; var pinned: Bool? = nil }
        let id: UUID
        let name: String
        let colorRaw: String
        let items: [Item]
        let archivedAt: Date
        /// 로그인 따로 쓰던 그룹: 그 저장소 식별자를 남겨 다시 열 때 로그인이 유지된다.
        var storeID: UUID? = nil
        var color: GroupColor { GroupColor(rawValue: colorRaw) ?? .purple }
    }

    private(set) var archivedGroups: [ArchivedGroup] = []

    private static var archiveURL: URL {
        URL.applicationSupportDirectory.appending(path: "ArchivedTabGroups.json")
    }

    /// 보관 파일을 읽지 못했으면(깨짐) 그 파일을 덮어쓰지 않게 옆으로 옮겨 둔다.
    private func loadArchivedGroups() {
        guard let data = try? Data(contentsOf: Self.archiveURL) else { return }
        if let list = try? JSONDecoder().decode([ArchivedGroup].self, from: data) {
            archivedGroups = list
        } else {
            archiveLoadedCleanly = false
            let backup = Self.archiveURL.deletingPathExtension().appendingPathExtension("broken.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: Self.archiveURL, to: backup)
        }
    }

    @discardableResult
    private func saveArchivedGroups() -> Bool {
        guard persistence != nil else { return true }  // 미리보기·데모 저장소에서는 파일을 쓰지 않는다.
        do {
            try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(archivedGroups)
            try data.write(to: Self.archiveURL, options: [.atomic, .completeFileProtection])
            // 방문한 주소 목록이라 기록 저장소처럼 iCloud 백업에서 뺀다.
            var url = Self.archiveURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    /// 그룹을 보관한다: 탭 주소를 남기고 그룹과 탭을 닫는다(실행 취소하면 그대로 되돌림).
    func archiveGroup(_ groupID: UUID) {
        guard let group = group(groupID) else { return }
        // 웹 주소가 아닌 탭(받은 PDF·문서)은 보관할 수 없어 닫지 않고 "그룹 없음"으로 옮겨 남긴다. 빈 새 탭은 그냥 닫는다.
        for tab in tabs where tab.groupID == groupID {
            if let url = tab.url, url.scheme != "http", url.scheme != "https" { tab.groupID = nil }
        }
        // 그룹 밖으로 뺀 문서 탭이 보관한 그룹의 로그인 저장소를 계속 쓰지 않게(12/17 리뷰).
        reconcileDataStores()
        let members = tabs.filter { $0.groupID == groupID }
        let items = members.compactMap { tab -> ArchivedGroup.Item? in
            guard let url = tab.url, url.scheme == "http" || url.scheme == "https" else { return nil }
            return .init(url: url, title: tab.title, pinned: tab.isPinned)
        }
        let archived = ArchivedGroup(id: UUID(), name: group.name, colorRaw: group.color.rawValue, items: items, archivedAt: Date(),
                                     storeID: group.storeID)
        archivedGroups.insert(archived, at: 0)
        // 파일에 못 쓰면 탭을 닫지 않는다(보관한 줄 알았는데 사라지는 일 없게).
        guard saveArchivedGroups() else {
            archivedGroups.removeAll { $0.id == archived.id }
            offerNotice("그룹을 보관하지 못했어요")
            return
        }
        closeGroup(groupID)
        // 보관한 탭은 "최근 닫은 탭"에 넣지 않는다(보관한 그룹에서 다시 연다).
        let archivedIDs = Set(members.map(\.id))
        recentlyClosed.removeAll { archivedIDs.contains($0.id) }
        // closeGroup이 띄운 실행 취소에 "보관 취소"를 더한다.
        let reopenGroup = undoAction
        undoOffer = UndoOffer(message: "'\(group.name)' 그룹을 보관했어요")
        undoAction = { [weak self] in
            guard let self else { return }
            // 그새 "보관한 그룹"에서 다시 열었으면 또 열지 않는다(그룹이 둘 생기지 않게).
            guard self.archivedGroups.contains(where: { $0.id == archived.id }) else { return }
            self.archivedGroups.removeAll { $0.id == archived.id }
            self.saveArchivedGroups()
            reopenGroup?()
        }
    }

    /// 보관한 그룹을 새 그룹으로 다시 연다(탭은 눌렀을 때 불러온다).
    func restoreArchivedGroup(_ id: UUID) {
        guard let archived = archivedGroups.first(where: { $0.id == id }) else { return }
        // 로그인 따로 쓰던 그룹은 같은 저장소로 되살린다. 그 저장소를 이미 다른 그룹이 쓰면 새 저장소로(격리는 유지).
        let storeID = archived.storeID.map { id in groups.contains { $0.storeID == id } ? UUID() : id }
        let group = TabGroup(name: archived.name, color: archived.color, storeID: storeID)
        groups.append(group)
        for item in archived.items {
            let tab = BrowserTab.restored(id: UUID(), url: item.url, title: item.title, groupID: group.id,
                                          lastActiveAt: Date(), interactionState: nil)
            tab.isPinned = item.pinned ?? false
            attachHandlers(to: tab)
            tabs.append(tab)
        }
        // 열린 탭을 먼저 저장한 뒤에 보관함에서 뺀다(그 사이 앱이 꺼져도 어느 한쪽에는 남게).
        saveNow()
        archivedGroups.removeAll { $0.id == id }
        saveArchivedGroups()
    }

    func deleteArchivedGroup(_ id: UUID) {
        let storeID = archivedGroups.first { $0.id == id }?.storeID
        archivedGroups.removeAll { $0.id == id }
        saveArchivedGroups()
        if let storeID { removeStoreLater(storeID, after: .zero) }
    }

    // MARK: - 오래 안 본 탭 정리

    /// 앱을 열 때 정리 제안이 있으면 그 탭 수 (카드 표시용).
    var staleSuggestion: Int?

    /// 기준보다 오래 안 본 일반 탭 (지금 보는 탭 제외).
    func staleTabs(threshold: StaleTabThreshold = .current) -> [BrowserTab] {
        guard let interval = threshold.interval else { return [] }
        let cutoff = Date().addingTimeInterval(-interval)
        // 이미 "오래된 탭" 그룹에 모아 둔 탭은 다시 제안하지 않는다(매일 "그룹으로 묶기"가 반복되던 것, 12/8 리뷰).
        let staleGroupID = groups.first { $0.name == Self.staleGroupName }?.id
        return tabs.filter { !$0.isPrivate && !$0.isPinned && $0.id != selectedID && $0.lastActiveAt < cutoff && ($0.groupID == nil || $0.groupID != staleGroupID) }
    }

    static let staleGroupName = "오래된 탭"

    /// 하루 한 번, 정리할 탭이 있으면 제안을 띄운다.
    func checkStaleTabs(force: Bool = false) {
        let defaults = UserDefaults.standard
        if !force, let last = defaults.object(forKey: SettingsKey.staleBannerLastShown) as? Date,
           Calendar.current.isDateInToday(last) { return }
        let count = staleTabs().count
        guard count > 0 else { return }
        staleSuggestion = count
        defaults.set(Date(), forKey: SettingsKey.staleBannerLastShown)
    }

    func dismissStaleSuggestion() {
        staleSuggestion = nil
    }

    func closeStaleTabs() {
        closeWithUndo(staleTabs())
        staleSuggestion = nil
    }

    /// "오래된 탭" 그룹으로 모아 접어둔다.
    func groupStaleTabs() {
        let stale = staleTabs()
        guard !stale.isEmpty else { staleSuggestion = nil; return }
        let existing = groups.first { $0.name == Self.staleGroupName }
        let group = existing ?? addGroup(name: Self.staleGroupName, color: .gray)
        let previous = stale.map { ($0, $0.groupID) }
        for tab in stale { tab.groupID = group.id }
        if let index = groups.firstIndex(where: { $0.id == group.id }) { groups[index].isCollapsed = true }
        staleSuggestion = nil
        reconcileDataStores()
        scheduleSave()
        // 저장소를 맞추며 탭 객체가 바뀔 수 있어 id로 되돌린다.
        let previousIDs = previous.map { ($0.0.id, $0.1) }
        offerUndo("탭 \(stale.count)개를 '오래된 탭' 그룹으로 옮겼어요") { [weak self] in
            guard let self else { return }
            for (id, groupID) in previousIDs { self.tab(id: id)?.groupID = groupID }
            if existing == nil { self.groups.removeAll { $0.id == group.id } }
            self.reconcileDataStores()
            self.scheduleSave()
        }
    }

    /// 보관함 "보관한 탭" 폴더에 북마크로 남기고 닫는다.
    func archiveStaleTabs(into library: LibraryStore) {
        let stale = staleTabs()
        guard !stale.isEmpty else { staleSuggestion = nil; return }
        let folder = library.folders.first { $0.name == "보관한 탭" } ?? library.addFolder(name: "보관한 탭")
        for tab in stale {
            if let url = tab.url { library.addBookmark(title: tab.title, url: url, folderID: folder.id) }
        }
        closeWithUndo(stale, message: "탭 \(stale.count)개를 보관함에 보관했어요")
        staleSuggestion = nil
    }

    #if DEBUG
    func seedDemo() {
        let work = addGroup(name: "업무")
        let trip = addGroup(name: "여행 준비")
        let urls: [(String, UUID?)] = [
            ("https://www.swift.org", work.id),
            ("https://developer.apple.com/documentation/webkit", work.id),
            ("https://en.wikipedia.org/wiki/Bouldering", trip.id),
            ("https://www.openstreetmap.org", trip.id),
            ("https://news.ycombinator.com", nil),
        ]
        for (string, group) in urls {
            newTab(url: URL(string: string), groupID: group, select: false)
        }
        toggleCollapsed(trip.id)
    }
    #endif
}
