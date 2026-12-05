import SwiftUI
import QuickLook

/// 메뉴 > 다운로드: 일반 탭에서 받은 파일 목록. 누르면 미리보기, 밀어서 삭제.
struct DownloadsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var files: [DownloadedFile] = []
    @State private var previewURL: URL?
    @State private var isConfirmingClear = false

    struct DownloadedFile: Identifiable, Hashable {
        let url: URL
        let size: Int
        let date: Date
        var id: URL { url }
    }

    var body: some View {
        NavigationStack {
            Group {
                if files.isEmpty {
                    ContentUnavailableView("받은 파일이 없어요", systemImage: "arrow.down.circle",
                                           description: Text("웹 페이지에서 내려받은 파일이 여기에 모여요."))
                } else {
                    List {
                        Section {
                            ForEach(files) { file in
                                Button { previewURL = file.url } label: { row(file) }
                                    .buttonStyle(.plain)
                                    .swipeActions {
                                        Button("삭제", role: .destructive) { delete(file) }
                                    }
                                    .contextMenu {
                                        ShareLink(item: file.url) { Label("공유", systemImage: "square.and.arrow.up") }
                                        #if DEBUG
                                        if let info = DownloadDiagnostics.info(for: file.url.lastPathComponent) {
                                            Button("원본 정보 복사 (테스트용)", systemImage: "doc.on.doc") { UIPasteboard.general.string = info }
                                        }
                                        #endif
                                        Button("삭제", systemImage: "trash", role: .destructive) { delete(file) }
                                    }
                            }
                        } footer: {
                            Text("파일 앱 > 나의 iPhone > Tiptoe > Downloads에서도 볼 수 있어요.")
                        }
                    }
                }
            }
            .navigationTitle("다운로드")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
                if !files.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("모두 지우기", role: .destructive) { isConfirmingClear = true }
                    }
                }
            }
            .confirmationDialog("받은 파일을 모두 지울까요?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("모두 지우기", role: .destructive) {
                    for file in files { try? FileManager.default.removeItem(at: file.url) }
                    reload()
                }
            }
            .quickLookPreview($previewURL)
            .onAppear(perform: reload)
        }
    }

    private func row(_ file: DownloadedFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(for: file.url))
                .font(.title3)
                .foregroundStyle(Color.tiptoeAccent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(file.size.formatted(.byteCount(style: .file))) · \(file.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func icon(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pdf": "doc.richtext"
        case "zip", "gz", "tar", "7z", "rar": "doc.zipper"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": "photo"
        case "mp4", "mov", "m4v": "film"
        case "mp3", "m4a", "wav", "aac": "music.note"
        default: "doc"
        }
    }

    private func delete(_ file: DownloadedFile) {
        try? FileManager.default.removeItem(at: file.url)
        withAnimation { files.removeAll { $0.id == file.id } }
    }

    private func reload() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: DownloadManager.folder, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        files = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return DownloadedFile(url: url, size: values.fileSize ?? 0, date: values.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.date > $1.date }
    }
}
