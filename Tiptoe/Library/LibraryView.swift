import SwiftUI
import UniformTypeIdentifiers

/// 보관함: 북마크(즐겨찾기·폴더) / 기록.
struct LibraryView: View {
    enum Section: String, CaseIterable, Identifiable {
        case bookmarks, history
        var id: String { rawValue }
        var label: String { self == .bookmarks ? "북마크" : "기록" }
    }

    let onOpen: (URL) -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var section: Section

    init(initialSection: Section = .bookmarks, onOpen: @escaping (URL) -> Void) {
        self.onOpen = onOpen
        _section = State(initialValue: initialSection)
    }
    @State private var query = ""

    @State private var isNamingFolder = false
    @State private var folderName = ""
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportDocument = HTMLFile(text: "")
    @State private var importResult: Int?
    @State private var isConfirmingClear = false

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    Picker("보기", selection: $section) {
                        ForEach(Section.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if !query.isEmpty {
                    searchResults
                } else if section == .bookmarks {
                    bookmarksContent
                } else {
                    historyContent
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "검색")
            .navigationTitle("보관함")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if section == .bookmarks {
                        Button("새 폴더", systemImage: "folder.badge.plus") {
                            folderName = ""
                            isNamingFolder = true
                        }
                    } else {
                        Button("기록 지우기", systemImage: "trash") { isConfirmingClear = true }
                            .disabled(library.history.isEmpty)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }.fontWeight(.semibold)
                }
            }
            .alert("새 폴더", isPresented: $isNamingFolder) {
                TextField("폴더 이름", text: $folderName)
                Button("취소", role: .cancel) {}
                Button("만들기") {
                    let name = folderName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { library.addFolder(name: name) }
                }
            }
            .confirmationDialog("기록 지우기", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("지난 1시간", role: .destructive) { library.clearHistory(since: Date().addingTimeInterval(-3600)) }
                Button("오늘", role: .destructive) { library.clearHistory(since: Calendar.current.startOfDay(for: Date())) }
                Button("전체", role: .destructive) { library.clearHistory(since: nil) }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.html]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                // 10MB가 넘는 파일은 읽지 않는다(L24).
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= BookmarkHTML.maxBytes else { importResult = 0; return }
                if let html = try? String(contentsOf: url, encoding: .utf8) {
                    importResult = library.importHTML(html)
                }
            }
            .fileExporter(isPresented: $isExporting, document: exportDocument,
                          contentType: .html, defaultFilename: "Tiptoe 북마크") { _ in }
            .alert("북마크 가져오기", isPresented: Binding(get: { importResult != nil }, set: { if !$0 { importResult = nil } })) {
                Button("확인") {}
            } message: {
                Text("\(importResult ?? 0)개를 가져왔어요.")
            }
        }
    }

    // MARK: - 북마크

    @ViewBuilder
    private var bookmarksContent: some View {
        SwiftUI.Section {
            NavigationLink {
                BookmarkListView(title: "즐겨찾기", folderID: nil, favoritesOnly: true, onOpen: open)
            } label: {
                LabeledContent {
                    Text("\(library.favorites.count)")
                } label: {
                    Label("즐겨찾기", systemImage: "star")
                }
            }
            ForEach(library.folders) { folder in
                NavigationLink {
                    BookmarkListView(title: folder.name, folderID: folder.id, favoritesOnly: false, onOpen: open)
                } label: {
                    LabeledContent {
                        Text("\(library.bookmarks(in: folder.id).count)")
                    } label: {
                        Label(folder.name, systemImage: "folder")
                    }
                }
                .swipeActions {
                    Button("삭제", role: .destructive) { library.delete(folder) }
                }
            }
        }

        let loose = library.bookmarks(in: nil)
        SwiftUI.Section(loose.isEmpty ? "" : "폴더 밖 북마크") {
            if library.bookmarks.isEmpty {
                ContentUnavailableView("북마크가 없어요", systemImage: "bookmark",
                                       description: Text("메뉴에서 \"북마크에 추가\"를 누르면 여기에 모여요."))
                    .listRowBackground(Color.clear)
            }
            ForEach(loose) { bookmark in
                BookmarkRow(bookmark: bookmark, onOpen: open)
            }
        }

        SwiftUI.Section {
            Button("HTML 파일에서 가져오기", systemImage: "square.and.arrow.down") { isImporting = true }
            Button("HTML 파일로 내보내기", systemImage: "square.and.arrow.up") {
                // 누를 때만 만든다(예전엔 화면을 다시 그릴 때마다 전체 북마크 HTML을 만들어 버벅였다).
                exportDocument = HTMLFile(text: library.exportHTML())
                isExporting = true
            }
                .disabled(library.bookmarks.isEmpty)
        } footer: {
            Text("다른 브라우저와 주고받을 수 있는 공통 북마크 파일 형식이에요.")
        }
    }

    // MARK: - 기록

    @ViewBuilder
    private var historyContent: some View {
        if library.history.isEmpty {
            ContentUnavailableView("기록이 없어요", systemImage: "clock",
                                   description: Text("시크릿 탭에서 본 페이지는 기록에 남지 않아요."))
                .listRowBackground(Color.clear)
        }
        ForEach(historyByDay, id: \.day) { group in
            SwiftUI.Section(group.title) {
                ForEach(group.entries) { entry in
                    Button {
                        if let url = entry.url { open(url) }
                    } label: {
                        HStack {
                            SiteRowContent(host: entry.host, title: entry.title, subtitle: entry.host)
                            Text(entry.visitedAt, format: .dateTime.hour().minute())
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("삭제", role: .destructive) { library.delete(entry) }
                    }
                }
            }
        }
    }

    private var historyByDay: [(day: Date, title: String, entries: [HistoryEntry])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: library.history) { calendar.startOfDay(for: $0.visitedAt) }
        return grouped.keys.sorted(by: >).map { day in
            let title: String
            if calendar.isDateInToday(day) { title = "오늘" }
            else if calendar.isDateInYesterday(day) { title = "어제" }
            else { title = day.formatted(.dateTime.month().day().weekday(.abbreviated)) }
            return (day, title, grouped[day] ?? [])
        }
    }

    // MARK: - 검색

    @ViewBuilder
    private var searchResults: some View {
        let marks = library.searchBookmarks(query)
        let visits = library.searchHistory(query)
        if marks.isEmpty && visits.isEmpty {
            ContentUnavailableView.search(text: query)
                .listRowBackground(Color.clear)
        }
        if !marks.isEmpty {
            SwiftUI.Section("북마크") {
                ForEach(marks) { BookmarkRow(bookmark: $0, onOpen: open) }
            }
        }
        if !visits.isEmpty {
            SwiftUI.Section("기록") {
                ForEach(visits) { entry in
                    Button {
                        if let url = entry.url { open(url) }
                    } label: {
                        SiteRowContent(host: entry.host, title: entry.title, subtitle: entry.host)
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    private func open(_ url: URL) {
        dismiss()
        onOpen(url)
    }
}

/// 폴더(또는 즐겨찾기) 안의 북마크 목록.
private struct BookmarkListView: View {
    let title: String
    let folderID: UUID?
    let favoritesOnly: Bool
    let onOpen: (URL) -> Void
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let items = favoritesOnly ? library.favorites : library.bookmarks(in: folderID)
        List {
            if items.isEmpty {
                ContentUnavailableView(favoritesOnly ? "즐겨찾기가 없어요" : "비어 있어요",
                                       systemImage: favoritesOnly ? "star" : "folder",
                                       description: Text(favoritesOnly ? "북마크를 길게 눌러 즐겨찾기에 추가하세요." : ""))
                    .listRowBackground(Color.clear)
            }
            ForEach(items) { BookmarkRow(bookmark: $0, onOpen: onOpen) }
        }
        .navigationTitle(title)
    }
}

/// 북마크 한 줄: 누르면 열기, 길게 누르면 편집 메뉴, 밀어서 삭제.
private struct BookmarkRow: View {
    let bookmark: Bookmark
    let onOpen: (URL) -> Void
    @Environment(LibraryStore.self) private var library
    @State private var isRenaming = false
    @State private var newTitle = ""

    var body: some View {
        Button {
            if let url = bookmark.url { onOpen(url) }
        } label: {
            HStack {
                SiteRowContent(host: bookmark.host, title: bookmark.title, subtitle: bookmark.host ?? bookmark.urlString)
                if bookmark.isFavorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                }
            }
        }
        .foregroundStyle(.primary)
        .swipeActions {
            Button("삭제", role: .destructive) { library.delete(bookmark) }
        }
        .contextMenu {
            Button(bookmark.isFavorite ? "즐겨찾기에서 빼기" : "즐겨찾기에 추가",
                   systemImage: bookmark.isFavorite ? "star.slash" : "star") {
                library.update(bookmark, isFavorite: !bookmark.isFavorite)
            }
            Button("이름 바꾸기", systemImage: "pencil") {
                newTitle = bookmark.title
                isRenaming = true
            }
            Menu("폴더로 이동", systemImage: "folder") {
                Button("폴더 없음") { library.update(bookmark, folderID: .some(nil)) }
                    .disabled(bookmark.folderID == nil)
                ForEach(library.folders) { folder in
                    Button(folder.name) { library.update(bookmark, folderID: .some(folder.id)) }
                        .disabled(bookmark.folderID == folder.id)
                }
            }
            Divider()
            Button("삭제", systemImage: "trash", role: .destructive) { library.delete(bookmark) }
        }
        .alert("이름 바꾸기", isPresented: $isRenaming) {
            TextField("이름", text: $newTitle)
            Button("취소", role: .cancel) {}
            Button("저장") {
                let title = newTitle.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { library.update(bookmark, title: title) }
            }
        }
    }
}

/// 목록 행 내용(파비콘 + 제목 + 부제). List 안에서 쓰는 간단한 버전.
struct SiteRowContent: View {
    let host: String?
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            FaviconView(image: FaviconLoader.shared.cachedIcon(for: host.flatMap { URL(string: "https://\($0)") }),
                        host: host, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline).lineLimit(1)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// 내보내기용 HTML 문서.
struct HTMLFile: FileDocument {
    static var readableContentTypes: [UTType] { [.html] }
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
