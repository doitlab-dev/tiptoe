import SwiftUI

/// 새 탭 페이지의 바로가기 칸들 + 마지막 "+" 칸.
/// 길게 누르면 이름 바꾸기·삭제. "+"는 `AddShortcutSheet`.
/// 아이콘이 아직 없는 바로가기(직접 추가한 사이트)는 그 사이트에서 아이콘을 한 번 받아 온다.
struct ShortcutsGrid: View {
    let onOpen: (URL) -> Void

    @Environment(LibraryStore.self) private var library
    @State private var isAdding = false
    @State private var renaming: Shortcut?
    @State private var nameDraft = ""
    /// 아이콘을 새로 받으면 올려서 칸을 다시 그린다.
    @State private var iconRefresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("바로가기")
                .font(.title3.bold())
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 18) {
                ForEach(library.shortcuts) { shortcut in
                    let _ = iconRefresh
                    Button {
                        if let url = shortcut.url { onOpen(url) }
                    } label: {
                        tile(title: shortcut.title) {
                            FaviconView(image: FaviconLoader.shared.cachedIcon(for: shortcut.url), host: shortcut.host, size: 60)
                                .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("이름 바꾸기", systemImage: "pencil") {
                            nameDraft = shortcut.title
                            renaming = shortcut
                        }
                        Button("삭제", systemImage: "trash", role: .destructive) {
                            withAnimation(.snappy) { library.delete(shortcut) }
                        }
                    }
                }
                Button { isAdding = true } label: {
                    tile(title: "추가") {
                        Image(systemName: "plus")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.tiptoeAccent)
                            .frame(width: 60, height: 60)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("바로가기 추가")
            }
        }
        .task(id: library.shortcuts.map(\.urlString)) {
            for url in library.shortcuts.compactMap(\.url) where FaviconLoader.shared.cachedIcon(for: url) == nil {
                if await FaviconLoader.shared.fetchSiteIcon(for: url) { iconRefresh += 1 }
            }
        }
        #if DEBUG
        .onAppear { if DebugLaunch.screen == "addshortcut" { isAdding = true } }
        #endif
        .sheet(isPresented: $isAdding) {
            AddShortcutSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("이름 바꾸기", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("이름", text: $nameDraft)
            Button("취소", role: .cancel) { renaming = nil }
            Button("저장") {
                if let renaming { library.rename(renaming, to: nameDraft) }
                renaming = nil
            }
        }
    }

    private func tile<Icon: View>(title: String, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 7) {
            icon()
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// "+"를 누르면 뜨는 시트: 주소로 직접 추가 + 인기 사이트.
/// 인기 사이트 아이콘은 미리 받아 오지 않는다(시트만 열어도 그 사이트들에 접속하게 되므로). 한 번 방문하면 파비콘이 보인다.
struct AddShortcutSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var isEnteringURL = false
    @State private var name = ""
    @State private var address = ""
    @State private var addressError: String?
    @FocusState private var focusedField: Field?

    private enum Field { case address, name }

    private struct PopularSite: Identifiable {
        let title: String
        let url: URL
        var id: String { url.absoluteString }
    }

    private let popular: [PopularSite] = [
        ("두잇랩", "https://doitlab.dev"),
        ("네이버", "https://www.naver.com"),
        ("Google", "https://www.google.com"),
        ("YouTube", "https://www.youtube.com"),
        ("다음", "https://www.daum.net"),
        ("X", "https://x.com"),
        ("Instagram", "https://www.instagram.com"),
        ("GitHub", "https://github.com"),
    ].map { PopularSite(title: $0.0, url: URL(string: $0.1)!) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    websiteCard
                    VStack(alignment: .leading, spacing: 14) {
                        Text("인기 사이트")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 16) {
                            ForEach(popular) { site in popularTile(site) }
                        }
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("새 탭에 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var websiteCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isEnteringURL.toggle() }
                if isEnteringURL { focusedField = .address }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 30)
                    Text("웹 사이트 추가")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isEnteringURL ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isEnteringURL {
                VStack(spacing: 10) {
                    TextField("주소 (예: doitlab.dev)", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.URL)
                        .submitLabel(.next)
                        .focused($focusedField, equals: .address)
                        .onSubmit { focusedField = .name }
                        .padding(12)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    TextField("이름 (비워 두면 사이트 주소)", text: $name)
                        .submitLabel(.done)
                        .focused($focusedField, equals: .name)
                        .onSubmit(addTyped)
                        .padding(12)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if let addressError {
                        Text(addressError)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button(action: addTyped) {
                        Text("추가")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.tiptoeAccent)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding([.horizontal, .bottom], 16)
                .transition(.opacity)
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func popularTile(_ site: PopularSite) -> some View {
        let added = library.hasShortcut(for: site.url)
        return Button {
            guard !added else { return }
            withAnimation(.snappy) { library.addShortcut(title: site.title, url: site.url) }
        } label: {
            VStack(spacing: 7) {
                FaviconView(image: FaviconLoader.shared.cachedIcon(for: site.url), host: site.url.host(), size: 54)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 18))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, added ? Color.tiptoeAccent : Color.secondary)
                            .offset(x: 5, y: 5)
                    }
                Text(site.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(added ? "\(site.title), 추가됨" : "\(site.title) 추가")
    }

    private func addTyped() {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // 검색어로 해석되면(점이 없는 낱말 등) 주소가 아니다.
        guard let url = AddressResolver.resolveForSaving(text),
              !url.absoluteString.hasPrefix(SearchEngine.current.searchURL),
              let scheme = url.scheme, scheme == "https" || scheme == "http" else {
            addressError = "주소를 확인해 주세요. 예: doitlab.dev"
            return
        }
        guard !library.hasShortcut(for: url) else {
            addressError = "이미 바로가기에 있어요."
            return
        }
        library.addShortcut(title: name, url: url)
        dismiss()
    }
}
