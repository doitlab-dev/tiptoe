import SwiftUI

/// iPad(넓은 화면) 왼쪽 탭 사이드바. Arc·Zen식 세로 탭: 그룹별로 묶고, 누르면 바로 그 탭으로.
/// 탭 화면(전체 화면)을 열지 않고 탭을 오가게 한다. 나중에 macOS 화면의 기본 틀로도 쓴다.
struct TabSidebar: View {
    let store: TabStore
    @Binding var showsPrivate: Bool
    let onHide: () -> Void

    private var visibleTabs: [BrowserTab] { store.tabs(isPrivate: showsPrivate) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if showsPrivate {
                        ForEach(visibleTabs) { row($0) }
                    } else {
                        ForEach(store.groups) { group in
                            let tabs = store.tabs(in: group.id)
                            if !tabs.isEmpty {
                                groupHeader(group, count: tabs.count)
                                if !group.isCollapsed { ForEach(tabs) { row($0) } }
                            }
                        }
                        let ungrouped = store.tabs(in: nil)
                        if !ungrouped.isEmpty {
                            if !store.groups.isEmpty {
                                Text("그룹 없음")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 14)
                                    .padding(.bottom, 4)
                            }
                            ForEach(ungrouped) { row($0) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 16)
            }
            modeSwitch
        }
        .frame(maxHeight: .infinity)
        .background(Color(.secondarySystemBackground).ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image("TiptoeWordmark")
                .resizable()
                .scaledToFit()
                .frame(height: 22)
                .accessibilityHidden(true)
            Spacer()
            Button {
                store.newTab(isPrivate: showsPrivate)
            } label: {
                Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel(showsPrivate ? "새 시크릿 탭" : "새 탭")
            Button(action: onHide) {
                Image(systemName: "sidebar.left").frame(width: 40, height: 40)
            }
            .accessibilityLabel("사이드바 숨기기")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
    }

    private func groupHeader(_ group: TabGroup, count: Int) -> some View {
        Button {
            withAnimation(.snappy) { store.toggleCollapsed(group.id) }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(group.color.color).frame(width: 8, height: 8)
                Text(group.name).font(.caption.weight(.semibold))
                if group.isolatesData {
                    Image(systemName: "person.badge.key").font(.caption2).foregroundStyle(.secondary)
                }
                Text("\(count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: group.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ tab: BrowserTab) -> some View {
        let isSelected = tab.id == store.selectedID
        return HStack(spacing: 10) {
            Button {
                store.select(tab)
            } label: {
                HStack(spacing: 10) {
                    TabIcon(tab: tab, size: 20)
                    Text(tab.displayTitle)
                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                store.closeByUser(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isSelected ? 1 : 0.6)
            .accessibilityLabel("탭 닫기")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 40)
        .background(isSelected ? Color(.systemBackground) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
        .contextMenu {
            Button("탭 닫기", systemImage: "xmark", role: .destructive) { store.closeByUser(tab) }
        }
    }

    private var modeSwitch: some View {
        Picker("탭 종류", selection: $showsPrivate) {
            Text("일반 \(store.tabs(isPrivate: false).count)").tag(false)
            Text("시크릿 \(store.tabs(isPrivate: true).count)").tag(true)
        }
        .pickerStyle(.segmented)
        .padding(12)
    }
}
