import SwiftUI

enum TabLayout: String, CaseIterable, Identifiable {
    case card, list
    var id: String { rawValue }
    var label: String { self == .list ? "목록형" : "카드형" }
}

/// 드래그 앤 드롭으로 옮기는 탭 표식. 다른 앱으로 끌려 나가도 의미 없는 문자열이 되도록 접두어를 붙인다.
private enum TabDrag {
    static let prefix = "tiptoe-tab:"
    static func payload(_ tab: BrowserTab) -> String { prefix + tab.id.uuidString }
    static func id(from items: [String]) -> UUID? {
        items.first.flatMap { $0.hasPrefix(prefix) ? UUID(uuidString: String($0.dropFirst(prefix.count))) : nil }
    }
}

/// 탭 화면. 카드형(그룹 칩 + 카드 그리드, 기본)과 목록형(그룹 섹션 + 검색)을 설정에서 고른다.
/// 끌어서 순서 이동(다른 탭 위에 놓으면 그 자리로), 그룹 칩·머리글에 놓으면 그 그룹으로. 카드형은 길게 누르면 메뉴가 뜨고 그 상태로 끌 수 있고,
/// 목록형은 메뉴 없이 길게 누르면 바로 끌린다(줄이 낮아 메뉴가 끌기를 가로챔).
/// 밀기: 밀면 멈춰서 그룹·닫기 버튼(12/14 사용자 요청: 묶기는 밀기 버튼, 끌기는 순서 이동). 밀기만으로는 닫지 않는다.
struct TabSwitcherView: View {
    let store: TabStore
    @Binding var showsPrivate: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.tabsLayout) private var layout: TabLayout = .card

    /// 카드형에서 고른 그룹 칩 (nil = 전체).
    @State private var chipGroupID: UUID?
    /// 로그인 따로 쓰기를 켜거나 끄려는 그룹(확인 창).
    @State private var isolationTarget: TabGroup?
    /// 드래그 중 손가락이 올라가 있는 칩·그룹 머리글 (강조 표시용). `.some(nil)` = 그룹 없음.
    @State private var dropTargetGroup: UUID??
    @State private var searchText = ""
    /// 목록형에서 밀어서 버튼을 드러낸 줄 (한 번에 하나).
    @State private var swipedTabID: UUID?
    /// 밀기 직후의 "탭 열기" 누르기를 무시한다(밀었는데 탭이 열리던 문제).
    @State private var swipeGate = SwipeGate()

    @State private var groupNameDraft = ""
    @State private var isNamingGroup = false
    @State private var tabForNewGroup: BrowserTab?
    @State private var renamingGroupID: UUID?
    /// 지금 끌고 있는 탭. 끄는 동안 다른 탭 위에 올라가면 바로 그 자리로 옮겨 보여 준다(12/15 사용자: 놓을 때까지 안 움직여 불완전해 보임).
    @State private var draggingTabID: UUID?
    /// 방금 자리를 바꾼 탭. 바꾼 뒤 그 탭이 손가락 밑으로 밀려 들어와 다시 바뀌며 왔다 갔다 하지 않게,
    /// 다른 탭으로 넘어갈 때까지는 이 탭과 다시 바꾸지 않는다(12/15 UI 테스트).
    @State private var lastSwapTargetID: UUID?
    @State private var lastSwapAt = Date.distantPast
    /// 끌기를 시작한 시각. 취소된 끌기의 기록이 남아 나중의 다른 끌기(외부 글자 등)에 쓰이지 않게 오래된 건 무시한다.
    @State private var dragStartedAt = Date.distantPast
    /// 목록형에서 밀어서 "그룹"을 누른 탭(그룹 고르기 창).
    @State private var groupPickTab: BrowserTab?

    private var visibleTabs: [BrowserTab] { store.tabs(isPrivate: showsPrivate) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if visibleTabs.isEmpty {
                emptyState
            } else if layout == .card {
                cardContent
            } else {
                listContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if let target = dropTargetGroup {
                    dropHint(target)
                } else if store.undoOffer != nil {
                    UndoToast(store: store).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomBar
            }
            .animation(.snappy(duration: 0.25), value: store.undoOffer)
            .animation(.snappy(duration: 0.2), value: dropTargetGroup)
        }
        .tint(Color.tiptoeAccent)
        .alert(renamingGroupID == nil ? "새 그룹" : "그룹 이름 바꾸기", isPresented: $isNamingGroup) {
            TextField("그룹 이름", text: $groupNameDraft)
            Button("취소", role: .cancel) { resetGroupDraft() }
            Button(renamingGroupID == nil ? "만들기" : "저장", action: commitGroupName)
        }
        .onChange(of: store.groups) {
            if let id = chipGroupID, store.group(id) == nil { chipGroupID = nil }
        }
        .confirmationDialog(isolationTarget.map { $0.isolatesData ? "'\($0.name)' 로그인 합치기" : "'\($0.name)' 로그인 따로 쓰기" } ?? "",
                            isPresented: Binding(get: { isolationTarget != nil }, set: { if !$0 { isolationTarget = nil } }),
                            titleVisibility: .visible, presenting: isolationTarget) { group in
            if group.isolatesData {
                Button("끄고 이 그룹 로그인 지우기", role: .destructive) { store.setIsolation(group.id, false) }
            } else {
                Button("로그인 따로 쓰기 켜기") { store.setIsolation(group.id, true) }
            }
            Button("취소", role: .cancel) {}
        } message: { group in
            Text(group.isolatesData
                 ? "이 그룹 탭은 다른 탭과 같은 로그인을 쓰게 돼요. 이 그룹에만 있던 로그인·사이트 데이터는 지워져요."
                 : "이 그룹 탭은 쿠키·로그인을 따로 보관해요. 같은 사이트에 다른 계정으로 로그인할 수 있어요. 열린 탭은 다시 불러오고 로그인은 새로 해야 해요.")
        }
        #if DEBUG
        .task {
            // -swipeOpen: 첫 카드·줄의 닫기 칸을 열어 둔다(시뮬레이터에서 밀기 화면 확인용).
            guard ProcessInfo.processInfo.arguments.contains("-swipeOpen") else { return }
            try? await Task.sleep(for: .seconds(1.5))
            swipedTabID = visibleTabs.first?.id
        }
        #endif
    }

    // MARK: - 머리

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(showsPrivate ? "시크릿 탭" : "탭")
                .font(.system(size: 28, weight: .bold))
            Text("\(visibleTabs.count)")
                .font(.title3)
                .foregroundStyle(.secondary)
            Spacer()
            if !showsPrivate { moreMenu }
            Button("완료") { dismiss() }
                .font(.body.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(height: 40)
                .tiptoeGlass(in: Capsule())
                // 빈 시크릿 목록을 보고 있어도 원래 보던 탭으로 돌아갈 수 있게(보던 탭이 있으면 켬).
                .disabled(store.selectedTab == nil)
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    /// 탭 화면 머리의 "더보기": 최근 닫은 탭, 중복 탭 정리, 보관한 그룹.
    private var moreMenu: some View {
        Menu {
            Section("최근 닫은 탭") {
                if store.recentlyClosed.isEmpty {
                    Text("없음")
                } else {
                    ForEach(store.recentlyClosed.prefix(10)) { item in
                        Button {
                            withAnimation(.snappy) { store.reopenClosed(item.id) }
                        } label: {
                            Text(item.title.isEmpty ? (item.url?.host() ?? "새 탭") : item.title)
                            if let host = item.url?.host() { Text(host) }
                        }
                    }
                }
            }
            let duplicates = store.duplicateTabs.count
            if duplicates > 0 {
                Section {
                    Button("중복 탭 \(duplicates)개 닫기", systemImage: "square.on.square.dashed") {
                        withAnimation(.snappy) { store.closeDuplicates() }
                    }
                }
            }
            if !store.archivedGroups.isEmpty {
                Section("보관한 그룹") {
                    ForEach(store.archivedGroups) { archived in
                        Menu("\(archived.name) · \(archived.items.count)개") {
                            Button("다시 열기", systemImage: "arrow.uturn.backward") {
                                withAnimation(.snappy) { store.restoreArchivedGroup(archived.id) }
                            }
                            Button("삭제", systemImage: "trash", role: .destructive) {
                                store.deleteArchivedGroup(archived.id)
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .tiptoeGlass(in: Circle())
        }
        .accessibilityLabel("탭 더보기")
    }

    // MARK: - 카드형

    private var cardTabs: [BrowserTab] {
        guard !showsPrivate, let id = chipGroupID else { return visibleTabs }
        return store.tabs(in: id)
    }

    private var cardContent: some View {
        VStack(spacing: 0) {
            if !showsPrivate { chipBar }
            ScrollView {
              VStack(spacing: 0) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                    ForEach(cardTabs) { tab in
                        TabCard(tab: tab, isSelected: tab.id == store.selectedID) { open(tab) } onClose: { if swipeGate.allowsTap { closeTab(tab) } }
                            .swipeToRevealClose(id: tab.id, openID: $swipedTabID, gate: swipeGate,
                                                revealHeight: TabCard.thumbnailHeight, showsGroupAction: !tab.isPrivate) {
                                closeTab(tab)
                            } groupPicker: { close in
                                groupPicker(for: tab, close: close)
                            }
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                            .contextMenu { tabMenu(tab) }
                            .draggable(TabDrag.payload(tab)) { dragPreview(tab) }
                            .dropDestination(for: String.self) { items, _ in
                                // "전체"는 그룹이 섞여 보이므로 순서만 바꾸고 그룹은 그대로(오늘 리뷰). 그룹 칩 화면은 같은 그룹끼리.
                                drop(items, before: tab, keepGroup: true)
                            } isTargeted: { hover($0, over: tab, keepGroup: true) }
                    }
                }
                // 마지막 카드 아래 빈 곳: 여기에 놓으면 맨 끝으로(예전엔 아무 일도 없어서 맨 뒤로 보내기 어려웠다).
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { items, _ in
                        dropAtEnd(items, of: cardTabs)
                    } isTargeted: { targeted in
                        if targeted { moveDraggedToEnd(of: cardTabs) }
                    }
              }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .animation(.snappy(duration: 0.25), value: cardTabs.map(\.id))
            }
        }
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "전체", count: visibleTabs.count, color: nil, selected: chipGroupID == nil) {
                    chipGroupID = nil
                }
                ForEach(store.groups) { group in
                    chip(title: group.name, count: store.tabs(in: group.id).count, color: group.color.color,
                         selected: chipGroupID == group.id, targeted: dropTargetGroup == .some(group.id), isolated: group.isolatesData) {
                        chipGroupID = group.id
                    }
                    .contextMenu { groupMenu(group) }
                    .dropDestination(for: String.self) { items, _ in
                        dropToGroup(items, group.id)
                    } isTargeted: { setTarget($0, group.id) }
                }
                Button {
                    beginNewGroup(moving: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .background(Color(.secondarySystemGroupedBackground), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("새 그룹")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .padding(.bottom, 10)
    }

    private func chip(title: String, count: Int, color: Color?, selected: Bool, targeted: Bool = false, isolated: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color {
                    Circle().fill(selected ? Color.white : color).frame(width: 8, height: 8)
                }
                Text(title).lineLimit(1)
                if isolated {
                    Image(systemName: "person.badge.key").font(.caption).accessibilityLabel("로그인 따로 씀")
                }
                Text("\(count)").opacity(0.65)
            }
            .font(.subheadline.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(selected ? Color.tiptoeAccent : (targeted ? Color.tiptoeAccent.opacity(0.15) : Color(.secondarySystemGroupedBackground)),
                        in: Capsule())
            .overlay {
                if targeted {
                    Capsule().strokeBorder(Color.tiptoeAccent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 목록형

    private var searching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private var searchResults: [BrowserTab] {
        let needle = searchText.lowercased()
        return visibleTabs.filter {
            $0.displayTitle.lowercased().contains(needle) || ($0.url?.absoluteString.lowercased().contains(needle) ?? false)
        }
    }

    /// 목록형: iOS 기본 목록. 길게 누르면 줄 자체가 들려 같은 그룹 안에서 순서를 바꾸고(나머지 줄이 비켜남),
    /// 그룹 이동·닫기는 밀기 버튼으로 한다(12/16 사용자: 끌기 동작이 부자연스러움 → 다른 그룹으로 넘어가며 줄이 튀던 방식 대신).
    private var listContent: some View {
        List {
            Section {
                searchField
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if searching {
                Section { ForEach(searchResults) { listRow($0) } }
            } else if showsPrivate {
                let tabs = visibleTabs
                Section {
                    ForEach(tabs) { listRow($0) }
                        .onMove { store.reorder(tabs.map(\.id), from: $0, to: $1) }
                }
            } else {
                ForEach(store.groups) { group in
                    let tabs = store.tabs(in: group.id)
                    Section {
                        if !group.isCollapsed {
                            ForEach(tabs) { listRow($0) }
                                .onMove { store.reorder(tabs.map(\.id), from: $0, to: $1) }
                        }
                    } header: {
                        sectionHeader(group: group, count: tabs.count)
                    }
                }
                let loose = store.tabs(in: nil)
                if !loose.isEmpty || !store.groups.isEmpty {
                    Section {
                        ForEach(loose) { listRow($0) }
                            .onMove { store.reorder(loose.map(\.id), from: $0, to: $1) }
                    } header: {
                        sectionHeader(group: nil, count: loose.count)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 56)
        .scrollDismissesKeyboard(.immediately)
        .animation(.snappy(duration: 0.25), value: store.groups)
        .confirmationDialog("그룹으로 이동", isPresented: Binding(get: { groupPickTab != nil }, set: { if !$0 { groupPickTab = nil } }),
                            titleVisibility: .visible, presenting: groupPickTab) { tab in
            ForEach(store.groups.filter { $0.id != tab.groupID }) { group in
                Button(group.name) { moveFromList(tab, to: group.id) }
            }
            if tab.groupID != nil {
                Button("그룹에서 빼기") { moveFromList(tab, to: nil) }
            }
            Button("새 그룹…") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { beginNewGroup(moving: tab) }
            }
            Button("취소", role: .cancel) {}
        }
    }

    /// 목록형 한 줄: 밀면 닫기·그룹 버튼(기본 목록 방식).
    private func listRow(_ tab: BrowserTab) -> some View {
        TabRow(tab: tab, isSelected: tab.id == store.selectedID, showsDivider: false,
               onOpen: { open(tab) }, onClose: { closeTab(tab) })
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color(.secondarySystemGroupedBackground))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !tab.isPinned {
                    Button("닫기", role: .destructive) { closeTab(tab) }
                }
                if !tab.isPrivate {
                    Button("그룹") { groupPickTab = tab }
                        .tint(Color.tiptoeAccent)
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button(tab.isPinned ? "고정 해제" : "고정") {
                    withAnimation(.snappy) { store.setPinned(tab, !tab.isPinned) }
                }
                .tint(.orange)
            }
            // 끌 수 없는 환경(VoiceOver 등)에서도 순서를 바꿀 수 있게.
            .accessibilityActions {
                if store.neighborInGroup(of: tab, offset: -1) != nil {
                    Button("앞으로 옮기기") { _ = withAnimation(.snappy) { store.moveTabWithinGroup(id: tab.id, offset: -1) } }
                }
                if store.neighborInGroup(of: tab, offset: 1) != nil {
                    Button("뒤로 옮기기") { _ = withAnimation(.snappy) { store.moveTabWithinGroup(id: tab.id, offset: 1) } }
                }
            }
    }

    private func moveFromList(_ tab: BrowserTab, to groupID: UUID?) {
        guard store.tabs.contains(where: { $0.id == tab.id }), groupID.map({ store.group($0) != nil }) ?? true else { return }
        let moved = withAnimation(.snappy(duration: 0.25)) { store.moveTab(id: tab.id, toGroup: groupID) }
        if moved { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("탭 검색", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if searching {
                Button("지우기", systemImage: "xmark.circle.fill") { searchText = "" }
                    // 목록(List) 줄 안이라 plain이 아니면 줄 어디를 눌러도 이 버튼이 눌린다(12/16 리뷰).
                    .buttonStyle(.plain)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func sectionHeader(group: TabGroup?, count: Int) -> some View {
        let targeted = dropTargetGroup == .some(group?.id)
        HStack(spacing: 9) {
            if let group {
                Circle().fill(group.color.color).frame(width: 10, height: 10)
            }
            Text(group?.name ?? "그룹 없음")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if group?.isolatesData == true {
                Image(systemName: "person.badge.key")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("로그인 따로 씀")
            }
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let group {
                Menu {
                    groupMenu(group)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(group.name) 그룹 메뉴")
                Button {
                    withAnimation(.snappy(duration: 0.25)) { store.toggleCollapsed(group.id) }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(group.isCollapsed ? -90 : 0))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(group.isCollapsed ? "펼치기" : "접기")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .frame(height: 46)
        .background(targeted ? Color.tiptoeAccent.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.tiptoeAccent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .contentShape(Rectangle())
        .textCase(nil)
        .foregroundStyle(.primary)
    }

    // MARK: - 드래그 앤 드롭

    private func dragPreview(_ tab: BrowserTab) -> some View {
        HStack(spacing: 10) {
            TabIcon(tab: tab, size: 24)
            Text(tab.displayTitle).font(.subheadline).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .frame(maxWidth: 260)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        // 미리보기는 끌기를 시작할 때 만들어진다: 어떤 탭을 끄는지 기억해 둔다.
        .onAppear {
            draggingTabID = tab.id
            dragStartedAt = Date()
            lastSwapTargetID = nil
        }
    }

    /// 끄는 탭이 다른 탭 위에 올라가면 바로 그 자리로 옮긴다(놓기 전에 자리가 보이게). 뒤쪽 탭 위면 그 뒤, 앞쪽이면 그 앞.
    private func hover(_ targeted: Bool, over target: BrowserTab, keepGroup: Bool) {
        // 바꾼 직후(애니메이션 동안)만 같은 탭과 다시 바꾸지 않는다: 그 뒤에는 되돌릴 수 있다(탭이 둘뿐일 때도).
        let justSwapped = target.id == lastSwapTargetID && Date().timeIntervalSince(lastSwapAt) < 0.45
        guard targeted, let id = draggingTabID, Date().timeIntervalSince(dragStartedAt) < 60, id != target.id, !justSwapped,
              let dragged = store.tabs.first(where: { $0.id == id }), dragged.isPrivate == target.isPrivate else { return }
        let moved = withAnimation(.snappy(duration: 0.22)) { store.moveTab(id: id, before: target.id, keepGroup: keepGroup) }
        if moved {
            lastSwapTargetID = target.id
            lastSwapAt = Date()
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    /// 마지막 카드 아래 빈 곳: 끄는 탭을 지금 보이는 목록의 맨 끝으로.
    private func moveDraggedToEnd(of list: [BrowserTab]) {
        guard let id = draggingTabID, Date().timeIntervalSince(dragStartedAt) < 60 else { return }
        moveToEnd(id, of: list)
    }

    @discardableResult
    private func moveToEnd(_ id: UUID, of list: [BrowserTab]) -> Bool {
        guard let last = list.last, last.id != id else { return true }
        let moved = withAnimation(.snappy(duration: 0.22)) { store.moveTab(id: id, before: last.id, keepGroup: true) }
        if moved {
            lastSwapTargetID = last.id
            UISelectionFeedbackGenerator().selectionChanged()
        }
        return moved
    }

    private func dropAtEnd(_ items: [String], of list: [BrowserTab]) -> Bool {
        guard let id = TabDrag.id(from: items) else { return false }
        draggingTabID = nil
        lastSwapTargetID = nil
        // 끄는 동안 다른 탭과 바뀌었어도 놓는 곳이 빈 곳이면 맨 끝으로.
        let moved = moveToEnd(id, of: list)
        if moved { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        return moved
    }

    private func drop(_ items: [String], before target: BrowserTab, keepGroup: Bool = false) -> Bool {
        guard let id = TabDrag.id(from: items) else { return false }
        // 끄는 동안 이미 자리를 옮겼으면 놓기만 한다(다시 옮기면 앞뒤가 뒤집힌다).
        if draggingTabID == id {
            draggingTabID = nil
            lastSwapTargetID = nil
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return true
        }
        guard id != target.id else { return false }
        let moved = withAnimation(.snappy(duration: 0.25)) { store.moveTab(id: id, before: target.id, keepGroup: keepGroup) }
        if moved { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        return moved
    }

    private func dropToGroup(_ items: [String], _ groupID: UUID?) -> Bool {
        dropTargetGroup = nil
        draggingTabID = nil
        lastSwapTargetID = nil
        guard let id = TabDrag.id(from: items) else { return false }
        let moved = withAnimation(.snappy(duration: 0.25)) { store.moveTab(id: id, toGroup: groupID) }
        if moved { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        return moved
    }

    private func setTarget(_ isTargeted: Bool, _ groupID: UUID?) {
        if isTargeted {
            dropTargetGroup = .some(groupID)
        } else if dropTargetGroup == .some(groupID) {
            dropTargetGroup = nil
        }
    }

    private func dropHint(_ target: UUID?) -> some View {
        Text(target.flatMap { store.group($0)?.name }.map { "‘\($0)’ 그룹으로 옮기기" } ?? "그룹에서 빼기")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Color(red: 0.19, green: 0.13, blue: 0.29), in: Capsule())
            .transition(.opacity)
    }

    // MARK: - 빈 화면

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: showsPrivate ? "eye.slash" : "square.on.square")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(showsPrivate ? "시크릿 탭이 없어요" : "열린 탭이 없어요")
                .font(.headline)
            if showsPrivate {
                Text("시크릿 탭을 모두 닫으면 쿠키와 사이트 데이터가 지워져요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
    }

    // MARK: - 메뉴

    private func cardNeighbors(of tab: BrowserTab) -> (prev: BrowserTab?, next: BrowserTab?) {
        let list = cardTabs
        guard let i = list.firstIndex(where: { $0.id == tab.id }) else { return (nil, nil) }
        return (i > 0 ? list[i - 1] : nil, i + 1 < list.count ? list[i + 1] : nil)
    }

    @ViewBuilder
    private func tabMenu(_ tab: BrowserTab) -> some View {
        Button(tab.isPinned ? "고정 해제" : "고정", systemImage: tab.isPinned ? "pin.slash" : "pin") {
            withAnimation(.snappy) { store.setPinned(tab, !tab.isPinned) }
        }
        if !tab.isPrivate {
            Menu("그룹으로 이동", systemImage: "folder") {
                ForEach(store.groups) { group in
                    Button(group.name) { _ = withAnimation(.snappy) { store.moveTab(id: tab.id, toGroup: group.id) } }
                        .disabled(tab.groupID == group.id)
                }
                Button("그룹 없음") { _ = withAnimation(.snappy) { store.moveTab(id: tab.id, toGroup: nil) } }
                    .disabled(tab.groupID == nil)
                Divider()
                Button("새 그룹…", systemImage: "plus") { beginNewGroup(moving: tab) }
            }
        }
        // 카드형 메뉴: 지금 보이는 카드 순서에서 바로 옆 카드와 자리를 바꾼다(그룹은 그대로).
        let neighbors = cardNeighbors(of: tab)
        Button("앞으로 옮기기", systemImage: "arrow.backward") {
            if let prev = neighbors.prev { _ = withAnimation(.snappy) { store.moveTab(id: tab.id, before: prev.id, keepGroup: true) } }
        }
        .disabled(neighbors.prev == nil)
        Button("뒤로 옮기기", systemImage: "arrow.forward") {
            if let next = neighbors.next { _ = withAnimation(.snappy) { store.moveTab(id: tab.id, before: next.id, keepGroup: true) } }
        }
        .disabled(neighbors.next == nil)
        Button("탭 닫기", systemImage: "xmark", role: .destructive) { closeTab(tab) }
    }

    /// 목록형 줄을 밀어 나온 "그룹" 버튼의 팝오버. 고르면 팝오버를 닫은 뒤에 옮긴다(팝오버 기준 줄이 사라지지 않게).
    private func groupPicker(for tab: BrowserTab, close: @escaping () -> Void) -> some View {
        // 그룹이 많아 화면을 넘으면 스크롤된다.
        ViewThatFits(in: .vertical) {
            groupPickerList(for: tab, close: close)
            ScrollView { groupPickerList(for: tab, close: close) }
        }
        .frame(width: 250)
        .frame(maxHeight: 440)
    }

    private func groupPickerList(for tab: BrowserTab, close: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("그룹으로 이동")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 4)
            ForEach(store.groups) { group in
                pickerRow(group.name, checked: tab.groupID == group.id) {
                    Circle().fill(group.color.color).frame(width: 10, height: 10)
                } action: {
                    move(tab, to: group.id, close: close)
                }
            }
            if tab.groupID != nil {
                pickerRow("그룹에서 빼기") {
                    Image(systemName: "folder.badge.minus").foregroundStyle(.secondary)
                } action: {
                    move(tab, to: nil, close: close)
                }
            }
            if !store.groups.isEmpty || tab.groupID != nil { Divider().padding(.vertical, 4) }
            pickerRow("새 그룹…") {
                Image(systemName: "plus").foregroundStyle(Color.tiptoeAccent)
            } action: {
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { beginNewGroup(moving: tab) }
            }
        }
        .padding(.bottom, 6)
    }

    private func pickerRow<Icon: View>(_ title: String, checked: Bool = false, @ViewBuilder icon: () -> Icon,
                                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon().frame(width: 20)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if checked {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.tiptoeAccent)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(checked)
    }

    private func move(_ tab: BrowserTab, to groupID: UUID?, close: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // 기다리는 사이 탭이 닫혔거나 그룹이 지워졌으면 옮기지 않는다.
            guard store.tabs.contains(where: { $0.id == tab.id }),
                  groupID.map({ store.group($0) != nil }) ?? true else { return }
            let moved = withAnimation(.snappy(duration: 0.25)) { store.moveTab(id: tab.id, toGroup: groupID) }
            if moved { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
    }

    @ViewBuilder
    private func groupMenu(_ group: TabGroup) -> some View {
        Button("이 그룹에 새 탭", systemImage: "plus") {
            store.newTab(groupID: group.id)
            dismiss()
        }
        Button("이름 바꾸기", systemImage: "pencil") {
            renamingGroupID = group.id
            groupNameDraft = group.name
            isNamingGroup = true
        }
        Menu("색상", systemImage: "paintpalette") {
            ForEach(GroupColor.allCases) { color in
                Button(color.label) { store.setColor(group.id, color) }
                    .disabled(group.color == color)
            }
        }
        Divider()
        Button(group.isolatesData ? "로그인 따로 쓰기 끄기" : "로그인 따로 쓰기", systemImage: "person.badge.key") {
            isolationTarget = group
        }
        if group.isolatesData {
            Button("이 그룹 로그인 지우기", systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                Task { await store.clearIsolatedData(group.id) }
            }
        }
        Divider()
        Button("그룹 보관 (탭 닫고 나중에 다시 열기)", systemImage: "archivebox") {
            withAnimation(.snappy) { store.archiveGroup(group.id) }
        }
        Button("그룹 해제 (탭은 유지)", systemImage: "folder.badge.minus") {
            withAnimation(.snappy) { store.deleteGroup(group.id) }
        }
        Button("그룹과 탭 모두 닫기", systemImage: "xmark", role: .destructive) {
            withAnimation(.snappy) { store.closeGroup(group.id) }
        }
    }

    // MARK: - 하단 바

    private var bottomBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                modeButton(title: "일반 \(store.tabs(isPrivate: false).count)", icon: nil, selected: !showsPrivate) {
                    showsPrivate = false
                }
                modeButton(title: "시크릿", icon: "eye.slash", selected: showsPrivate) {
                    showsPrivate = true
                }
            }
            .padding(3)
            .background(Color(.tertiarySystemFill), in: Capsule())

            if !showsPrivate {
                Button {
                    beginNewGroup(moving: nil)
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.body)
                        .frame(width: 46, height: 46)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel("새 그룹")
            }

            Button {
                store.newTab(groupID: showsPrivate ? nil : chipGroupID, isPrivate: showsPrivate)
                dismiss()
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 46)
                    .background(Color.tiptoeAccent, in: Capsule())
            }
            .accessibilityLabel(showsPrivate ? "새 시크릿 탭" : "새 탭")
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .padding(7)
        .tiptoeGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    private func modeButton(title: String, icon: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { action() }
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(selected ? Color(.systemBackground) : .clear, in: Capsule())
            .shadow(color: .black.opacity(selected ? 0.08 : 0), radius: 3, y: 1)
            .contentShape(Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 동작

    private func open(_ tab: BrowserTab) {
        guard swipeGate.allowsTap else { return }
        // 밀어서 버튼을 드러낸 카드·줄이 있으면 먼저 접기만 한다.
        if swipedTabID != nil {
            swipedTabID = nil
            return
        }
        store.select(tab)
        dismiss()
    }

    /// 마지막 탭을 닫으면 새 탭이 생기므로, 목록을 보여 주지 않고 바로 그 새 탭으로 돌아간다.
    private func closeTab(_ tab: BrowserTab) {
        // 밀어서 닫기와 X 버튼이 겹쳐 두 번 불려도 한 번만 처리한다.
        guard store.tabs.contains(where: { $0.id == tab.id }) else { return }
        // 고정한 탭은 고정을 풀어야 닫힌다(카드형 밀기 닫기 버튼 등).
        if tab.isPinned {
            store.offerNotice("고정한 탭은 고정을 풀어야 닫을 수 있어요")
            return
        }
        // 닫는 애니메이션 중에 일반/시크릿을 바꿔도 닫히는 탭 쪽 기준으로 판단한다.
        // 보고 있던 탭일 때만: 그래야 새 탭이 생긴다(다른 쪽 탭을 보는 중이면 빈 목록을 그대로 보여 준다).
        let wasLast = store.tabs(isPrivate: tab.isPrivate).count == 1 && showsPrivate == tab.isPrivate
            && store.selectedTab?.id == tab.id
        guard wasLast else {
            withAnimation(.snappy) { store.closeWithUndo([tab]) }
            return
        }
        // 마지막 탭: 목록에 새 탭 카드가 튀어나왔다가 화면이 내려가는 어수선한 장면 없이(12/1 사용자),
        // 애니메이션 없이 닫고 탭 화면도 바로 닫아 새 탭(+실행 취소 알림)을 보여 준다. Safari와 같은 흐름.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            store.closeWithUndo([tab])
            dismiss()
        }
    }

    private func beginNewGroup(moving tab: BrowserTab?) {
        renamingGroupID = nil
        tabForNewGroup = tab
        groupNameDraft = ""
        isNamingGroup = true
    }

    private func commitGroupName() {
        let name = groupNameDraft.trimmingCharacters(in: .whitespaces)
        defer { resetGroupDraft() }
        guard !name.isEmpty else { return }
        if let id = renamingGroupID {
            store.rename(id, to: name)
        } else {
            let group = store.addGroup(name: name)
            if let tab = tabForNewGroup { store.moveTab(id: tab.id, toGroup: group.id) }
            if layout == .card { chipGroupID = group.id }
        }
    }

    private func resetGroupDraft() {
        groupNameDraft = ""
        tabForNewGroup = nil
        renamingGroupID = nil
    }
}

// MARK: - 목록형 행

private struct TabRow: View {
    let tab: BrowserTab
    let isSelected: Bool
    let showsDivider: Bool
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    TabIcon(tab: tab, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.displayTitle)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.tiptoeAccent : .primary)
                            .lineLimit(1)
                        Text(tab.url?.host() ?? "시작 페이지")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if tab.isPinned {
                // 고정한 탭은 닫기 대신 고정 표시(고정을 풀어야 닫힌다).
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.tiptoeAccent)
                    .frame(width: 40, height: 40)
                    .accessibilityLabel("고정됨")
            } else {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("탭 닫기")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: 56)
        // 선택 줄도 불투명 바탕 위에 색을 얹는다(밀 때 뒤의 버튼이 비치지 않게).
        .background(isSelected ? Color.tiptoeAccent.opacity(0.16) : Color.clear)
        .background(Color(.secondarySystemGroupedBackground))
        .overlay(alignment: .top) {
            if showsDivider && !isSelected {
                Divider().padding(.leading, 52)
            }
        }
    }
}

// MARK: - 카드형

private struct TabCard: View {
    static let thumbnailHeight: CGFloat = 200

    let tab: BrowserTab
    let isSelected: Bool
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onOpen) {
                Group {
                    if tab.url == nil {
                        NewTabPreview()
                    } else if let snapshot = tab.snapshot {
                        Image(uiImage: snapshot)
                            .resizable()
                            .scaledToFill()
                    } else {
                        FaviconView(image: tab.favicon, host: tab.url?.host(), size: 44)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(.systemBackground))
                    }
                }
                .frame(height: Self.thumbnailHeight, alignment: .top)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(isSelected ? Color.tiptoeAccent : Color.primary.opacity(0.06), lineWidth: isSelected ? 3 : 1)
                }
                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                if tab.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.tiptoeAccent, in: Circle())
                        .frame(width: 40, height: 40)
                        .accessibilityLabel("고정됨")
                } else {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Color.black.opacity(0.45), in: Circle())
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("탭 닫기")
                }
            }

            HStack(spacing: 6) {
                TabIcon(tab: tab, size: 16)
                Text(tab.displayTitle)
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.tiptoeAccent : .primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
    }
}

extension BrowserTab {
    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host() ?? "새 탭"
    }
}

/// 탭 아이콘: 빈 탭(시작 페이지)은 Tiptoe 발자국, 그 외는 사이트 파비콘.
struct TabIcon: View {
    let tab: BrowserTab
    let size: CGFloat

    var body: some View {
        if tab.url == nil {
            Image("TiptoeSymbol")
                .resizable()
                .scaledToFit()
                .padding(size * 0.12)
                .frame(width: size, height: size)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
                .accessibilityHidden(true)
        } else {
            FaviconView(image: tab.favicon, host: tab.url?.host(), size: size)
        }
    }
}

/// 카드형에서 빈 탭 미리보기: 시작 페이지를 축소해 보여 준다.
private struct NewTabPreview: View {
    var body: some View {
        VStack(spacing: 12) {
            Image("TiptoeSymbol")
                .resizable()
                .scaledToFit()
                .frame(width: 34, height: 34)
            Capsule()
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
                .frame(height: 22)
                .overlay(alignment: .leading) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 8)
                }
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityHidden(true)
    }
}
