import SwiftUI

/// 주소 입력 중 화면: 검색 행 + 열린 탭 중 일치하는 것.
/// 검색어 자동완성은 입력 내용이 검색엔진으로 전송되므로 넣지 않는다.
struct AddressSuggestions: View {
    let query: String
    let current: BrowserTab
    let store: TabStore
    let onOpen: (URL) -> Void
    @Environment(LibraryStore.self) private var library
    /// 밀어서 닫기 버튼을 드러낸 "최근 본 탭" 줄 (한 번에 하나).
    @State private var swipedTabID: UUID?
    @State private var swipeGate = SwipeGate()

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    /// 입력값이 현재 주소 그대로면(편집 시작 직후) 검색어로 보지 않는다.
    private var isFreshQuery: Bool {
        !trimmed.isEmpty && trimmed != current.url?.absoluteString
    }

    private var matchingTabs: [BrowserTab] {
        let pool = store.tabs(isPrivate: current.isPrivate).filter { $0.id != current.id && $0.url != nil }
        guard isFreshQuery else {
            return Array(pool.sorted { $0.lastActiveAt > $1.lastActiveAt }.prefix(4))
        }
        let needle = trimmed.lowercased()
        return pool.filter {
            $0.displayTitle.lowercased().contains(needle) || ($0.url?.absoluteString.lowercased().contains(needle) ?? false)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if isFreshQuery, let url = AddressResolver.resolve(trimmed) {
                    Button {
                        onOpen(url)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: url.absoluteString.hasPrefix(SearchEngine.current.searchURL) ? "magnifyingglass" : "globe")
                                .foregroundStyle(.secondary)
                                .frame(width: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(trimmed).lineLimit(1)
                                Text(url.absoluteString.hasPrefix(SearchEngine.current.searchURL) ? "\(SearchEngine.current.name)에서 검색" : "사이트로 이동")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }

                if !matchingTabs.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(isFreshQuery ? "열린 탭" : "최근 본 탭")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                        VStack(spacing: 0) {
                            ForEach(Array(matchingTabs.enumerated()), id: \.element.id) { index, other in
                                // 밀면 닫기 버튼이 드러나고, 눌러야 그 탭이 닫힌다(실행 취소 가능).
                                SwipeActionRow(id: other.id, openID: $swipedTabID, showsGroupAction: false,
                                               onClose: { store.closeWithUndo([other]) }, gate: swipeGate) { _ in
                                Button {
                                    guard swipeGate.allowsTap else { return }
                                    if swipedTabID != nil { swipedTabID = nil; return }
                                    store.select(other)
                                } label: {
                                    SiteRow(favicon: other.favicon, host: other.url?.host(), title: other.displayTitle, subtitle: other.url?.host() ?? "") {
                                        Text("탭으로 이동")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.tiptoeAccent)
                                            .padding(.horizontal, 9)
                                            .frame(height: 24)
                                            .background(Color.tiptoeAccent.opacity(0.12), in: Capsule())
                                            .fixedSize()
                                    }
                                }
                                .buttonStyle(.plain)
                                // 밀 때 뒤의 버튼이 비치지 않게 불투명 바탕.
                                .background(Color(.secondarySystemGroupedBackground))
                                } groupPicker: { _ in EmptyView() }
                                .contextMenu {
                                    Button("탭 닫기", systemImage: "xmark", role: .destructive) { store.closeWithUndo([other]) }
                                }
                                if index < matchingTabs.count - 1 {
                                    Divider().padding(.leading, 58)
                                }
                            }
                        }
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                }

                if isFreshQuery && !current.isPrivate {
                    let marks = Array(library.searchBookmarks(trimmed).prefix(4))
                    let markURLs = Set(marks.map(\.urlString))
                    let visits = library.searchHistory(trimmed, limit: 6).filter { !markURLs.contains($0.urlString) }.prefix(4)
                    if !marks.isEmpty || !visits.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("북마크와 기록")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                            VStack(spacing: 0) {
                                ForEach(marks) { bookmark in
                                    libraryRow(url: bookmark.url, host: bookmark.host, title: bookmark.title, icon: "bookmark.fill")
                                    Divider().padding(.leading, 58)
                                }
                                ForEach(Array(visits)) { entry in
                                    libraryRow(url: entry.url, host: entry.host, title: entry.title, icon: "clock")
                                    Divider().padding(.leading, 58)
                                }
                            }
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func libraryRow(url: URL?, host: String?, title: String, icon: String) -> some View {
        Button {
            if let url { onOpen(url) }
        } label: {
            SiteRow(favicon: FaviconLoader.shared.cachedIcon(for: url), host: host, title: title, subtitle: host ?? "") {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }
}
