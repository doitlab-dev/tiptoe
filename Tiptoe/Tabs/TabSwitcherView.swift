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
/// 두 보기 모두: 탭을 길게 눌러 끌어서 순서·그룹 이동, 다른 탭 위에 잠깐 머물렀다 놓으면 묶기, 길게 눌러 메뉴.
/// 밀기: 카드형은 밀면 가운데 닫기 버튼, 목록형은 밀면 멈춰서 그룹·닫기 버튼. 밀기만으로는 닫지 않는다.
struct TabSwitcherView: View {
    let store: TabStore
    @Binding var showsPrivate: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.tabsLayout) private var layout: TabLayout = .card

    /// 카드형에서 고른 그룹 칩 (nil = 전체).
    @State private var chipGroupID: UUID?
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
    /// 탭 위에 탭을 올려 묶을 때 함께 새 그룹에 넣을 아래쪽 탭.
    @State private var partnerForNewGroup: BrowserTab?
    /// 끄는 탭이 올라가 있는 탭. 잠깐(0.5초) 머물면 `mergeTargetID`가 돼서 놓을 때 묶는다.
    @State private var hoverTabID: UUID?
    @State private var mergeTargetID: UUID?
    @State private var mergeTimer: Task<Void, Never>?
    /// 지금 끌고 있는 탭 (자기 자신 위에서 묶기 표시가 뜨지 않게).
    @State private var draggingTabID: UUID?
    @State private var renamingGroupID: UUID?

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
                } else if let hint = mergeHintText {
                    hintCapsule(hint)
                } else if store.undoOffer != nil {
                    UndoToast(store: store).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                bottomBar
            }
            .animation(.snappy(duration: 0.25), value: store.undoOffer)
            .animation(.snappy(duration: 0.2), value: dropTargetGroup)
            .animation(.snappy(duration: 0.2), value: mergeHintText)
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
        // 끌기를 취소하거나 화면을 바꾸면 묶기 표시(테두리·안내)가 남지 않게 지운다.
        .onChange(of: showsPrivate) { clearMergeHover(); draggingTabID = nil }
        .onChange(of: layout) { clearMergeHover(); draggingTabID = nil }
        .onDisappear { clearMergeHover(); draggingTabID = nil }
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

    // MARK: - 카드형

    private var cardTabs: [BrowserTab] {
        guard !showsPrivate, let id = chipGroupID else { return visibleTabs }
        return store.tabs(in: id)
    }

    private var cardContent: some View {
        VStack(spacing: 0) {
            if !showsPrivate { chipBar }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                    ForEach(cardTabs) { tab in
                        TabCard(tab: tab, isSelected: tab.id == store.selectedID) { open(tab) } onClose: { if swipeGate.allowsTap { closeTab(tab) } }
                            .swipeToRevealClose(id: tab.id, openID: $swipedTabID, gate: swipeGate,
                                                revealHeight: TabCard.thumbnailHeight) { closeTab(tab) }
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                            .contextMenu { tabMenu(tab) }
                            .draggable(TabDrag.payload(tab)) { dragPreview(tab) }
                            .overlay { mergeHighlight(tab, cornerRadius: 18) }
                            .scaleEffect(mergeTargetID == tab.id ? 1.05 : 1)
                            .animation(.snappy(duration: 0.2), value: mergeTargetID)
                            .dropDestination(for: String.self) { items, _ in
                                dropOnTab(items, target: tab)
                            } isTargeted: { hoverTab($0, tab) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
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
                         selected: chipGroupID == group.id, targeted: dropTargetGroup == .some(group.id)) {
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

    private func chip(title: String, count: Int, color: Color?, selected: Bool, targeted: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color {
                    Circle().fill(selected ? Color.white : color).frame(width: 8, height: 8)
                }
                Text(title).lineLimit(1)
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

    private var listContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                searchField
                if searching {
                    rowsCard(searchResults)
                        .padding(.top, 10)
                } else if showsPrivate {
                    rowsCard(visibleTabs)
                        .padding(.top, 10)
                } else {
                    ForEach(store.groups) { group in
                        let tabs = store.tabs(in: group.id)
                        sectionHeader(group: group, count: tabs.count)
                        if !group.isCollapsed && !tabs.isEmpty {
                            rowsCard(tabs)
                        }
                    }
                    let loose = store.tabs(in: nil)
                    if !loose.isEmpty || !store.groups.isEmpty {
                        sectionHeader(group: nil, count: loose.count)
                        if !loose.isEmpty { rowsCard(loose) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.25), value: visibleTabs.map(\.id))
            .animation(.snappy(duration: 0.25), value: store.groups)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("탭 검색", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if searching {
                Button("지우기", systemImage: "xmark.circle.fill") { searchText = "" }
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
        .padding(.top, 12)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            dropToGroup(items, group?.id)
        } isTargeted: { setTarget($0, group?.id) }
    }

    private func rowsCard(_ tabs: [BrowserTab]) -> some View {
        VStack(spacing: 0) {
            ForEach(tabs) { tab in
                SwipeActionRow(id: tab.id, openID: $swipedTabID,
                               showsGroupAction: !tab.isPrivate && !store.groups.isEmpty,
                               onClose: { closeTab(tab) }, gate: swipeGate) { close in
                    TabRow(tab: tab, isSelected: tab.id == store.selectedID, showsDivider: tab.id != tabs.first?.id,
                           onOpen: { open(tab) }, onClose: { if swipeGate.allowsTap { close() } })
                } groupPicker: { close in
                    groupPicker(for: tab, close: close)
                }
                .contextMenu { tabMenu(tab) }
                .draggable(TabDrag.payload(tab)) { dragPreview(tab) }
                .overlay { mergeHighlight(tab, cornerRadius: 0) }
                .dropDestination(for: String.self) { items, _ in
                    dropOnTab(items, target: tab)
                } isTargeted: { hoverTab($0, tab) }
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        .onAppear { draggingTabID = tab.id }
    }

    private func drop(_ items: [String], before target: BrowserTab) -> Bool {
        guard let id = TabDrag.id(from: items), id != target.id else { return false }
        let moved = withAnimation(.snappy(duration: 0.25)) { store.moveTab(id: id, before: target.id) }
        if moved { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        return moved
    }

    // MARK: 탭 위에 탭을 놓아 묶기

    /// 탭 위에 잠깐 머물면 묶기 상태가 된다. 바로 놓으면 지금처럼 순서만 바꾼다.
    private func hoverTab(_ isTargeted: Bool, _ tab: BrowserTab) {
        if isTargeted {
            guard hoverTabID != tab.id else { return }
            mergeTimer?.cancel()
            mergeTargetID = nil
            // 끌고 있는 탭 자신 위, 시크릿 탭(그룹 없음)에서는 묶지 않는다.
            // 이미 같은 그룹이면 묶을 게 없으니 순서 바꾸기만 한다(12/8 리뷰: 같은 그룹인데 "그룹에 넣기"가 뜨고 맨 끝으로 튕김).
            let dragged = draggingTabID.flatMap { id in store.tabs.first { $0.id == id } }
            let sameGroup = dragged != nil && tab.groupID != nil && dragged?.groupID == tab.groupID
            guard tab.id != draggingTabID, !tab.isPrivate, !sameGroup else {
                hoverTabID = nil
                return
            }
            hoverTabID = tab.id
            mergeTimer = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, hoverTabID == tab.id else { return }
                mergeTargetID = tab.id
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
        } else if hoverTabID == tab.id {
            clearMergeHover()
        }
    }

    private func clearMergeHover() {
        mergeTimer?.cancel()
        mergeTimer = nil
        hoverTabID = nil
        mergeTargetID = nil
    }

    private func dropOnTab(_ items: [String], target: BrowserTab) -> Bool {
        let merging = mergeTargetID == target.id
        clearMergeHover()
        draggingTabID = nil
        guard let id = TabDrag.id(from: items), id != target.id else { return false }
        guard merging, let dragged = store.tabs.first(where: { $0.id == id }), !dragged.isPrivate else {
            return drop(items, before: target)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let groupID = target.groupID {
            // 아래 탭이 그룹에 있으면 그 그룹으로 들어간다(폴더 위에 놓기처럼).
            withAnimation(.snappy(duration: 0.25)) { _ = store.moveTab(id: id, toGroup: groupID) }
        } else {
            // 둘 다 그룹 밖이면 두 탭으로 새 그룹을 만든다(이름은 물어본다).
            renamingGroupID = nil
            tabForNewGroup = dragged
            partnerForNewGroup = target
            groupNameDraft = ""
            isNamingGroup = true
        }
        return true
    }

    private var mergeHintText: String? {
        guard let hoverID = hoverTabID, let target = store.tabs.first(where: { $0.id == hoverID }), !target.isPrivate else { return nil }
        guard mergeTargetID == hoverID else { return "잠깐 그대로 두면 함께 묶어요" }
        if let name = target.groupID.flatMap({ store.group($0)?.name }) { return "‘\(name)’ 그룹에 넣기" }
        return "놓으면 새 그룹으로 묶어요"
    }

    @ViewBuilder
    private func mergeHighlight(_ tab: BrowserTab, cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(Color.tiptoeAccent, lineWidth: 3)
            .background(Color.tiptoeAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .opacity(mergeTargetID == tab.id ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func hintCapsule(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Color(red: 0.19, green: 0.13, blue: 0.29), in: Capsule())
            .transition(.opacity)
    }

    private func dropToGroup(_ items: [String], _ groupID: UUID?) -> Bool {
        dropTargetGroup = nil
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

    @ViewBuilder
    private func tabMenu(_ tab: BrowserTab) -> some View {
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
            Divider().padding(.vertical, 4)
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
        partnerForNewGroup = nil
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
            // 탭 위에 놓아 묶은 경우: 아래 탭을 먼저 넣고 끈 탭을 그 뒤에.
            if let partner = partnerForNewGroup { store.moveTab(id: partner.id, toGroup: group.id) }
            if let tab = tabForNewGroup { store.moveTab(id: tab.id, toGroup: group.id) }
            if layout == .card { chipGroupID = group.id }
        }
    }

    private func resetGroupDraft() {
        groupNameDraft = ""
        tabForNewGroup = nil
        partnerForNewGroup = nil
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
