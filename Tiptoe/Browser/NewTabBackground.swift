import SwiftUI
import PhotosUI

/// 새 탭 페이지 배경 사진. 사진첩에서 고른 사진 한 장을 앱 안(Application Support)에 저장한다.
/// 사진 선택은 시스템 사진 선택 창(PhotosPicker)이라 사진 접근 권한을 묻지 않는다
/// (기본 브라우저 권한 조건: 사진 보관함 읽기 권한 설명을 넣지 않는다, CLAUDE.md).
@MainActor
enum NewTabBackground {
    private static var fileURL: URL {
        URL.applicationSupportDirectory.appending(path: "NewTabBackground.jpg")
    }

    /// 바뀔 때마다 올라가는 값. 화면은 이 값을 `@AppStorage`로 지켜보고 다시 그린다.
    static let versionKey = "newTab.backgroundVersion"

    private static var cache: (version: Int, image: UIImage?)?

    static func image(version: Int) -> UIImage? {
        guard version > 0 else { return nil }
        if let cache, cache.version == version { return cache.image }
        let image = (try? Data(contentsOf: fileURL)).flatMap(UIImage.init(data:))
        cache = (version, image)
        return image
    }

    /// 고른 사진을 화면 크기에 맞게 줄여 저장한다. 실패하면 false.
    static func save(_ data: Data) -> Bool {
        // 너무 큰 원본(50MB 넘는 사진)은 받지 않는다(메모리, L26).
        guard data.count <= 50 * 1024 * 1024, let source = UIImage(data: data) else { return false }
        let longest: CGFloat = 2200
        let scale = min(1, longest / max(source.size.width, source.size.height))
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.85) else { return false }
        do {
            try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            try jpeg.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            return false
        }
        bumpVersion()
        return true
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        UserDefaults.standard.set(0, forKey: versionKey)
        cache = nil
    }

    private static func bumpVersion() {
        let next = UserDefaults.standard.integer(forKey: versionKey) + 1
        UserDefaults.standard.set(next, forKey: versionKey)
    }
}

/// 설정 > 새 탭의 "배경 사진" 칸.
struct NewTabBackgroundSection: View {
    @AppStorage(NewTabBackground.versionKey) private var version = 0
    @State private var selection: PhotosPickerItem?
    @State private var isLoading = false
    @State private var failed = false

    var body: some View {
        Section {
            if let image = NewTabBackground.image(version: version) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 160)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .accessibilityLabel("지금 배경 사진")
            }
            PhotosPicker(selection: $selection, matching: .images) {
                HStack {
                    Label(version > 0 ? "다른 사진 고르기" : "사진에서 고르기", systemImage: "photo")
                    Spacer()
                    if isLoading { ProgressView() }
                }
            }
            if version > 0 {
                Button("배경 없애기", role: .destructive) { NewTabBackground.remove() }
            }
        } header: {
            Text("배경 사진")
        } footer: {
            Text(failed ? "사진을 불러오지 못했어요. 다른 사진을 골라 주세요." : "고른 사진은 이 기기 안에만 저장돼요.")
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            isLoading = true
            failed = false
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                failed = !(data.map(NewTabBackground.save) ?? false)
                isLoading = false
                selection = nil
            }
        }
    }
}
