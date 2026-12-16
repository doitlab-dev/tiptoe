import SwiftUI
import PhotosUI

/// 새 탭 페이지 배경. 기본 배경(단색·그라데이션·일러스트, 앱에 들어 있음) 또는 사진첩에서 고른 사진 한 장.
/// 사진은 앱 안(Application Support)에 저장하고, 사진 선택은 시스템 선택 창(PhotosPicker)이라 사진 접근 권한을 묻지 않는다
/// (기본 브라우저 권한 조건: 사진 보관함 읽기 권한 설명을 넣지 않는다, CLAUDE.md).
/// 12/16: 새 탭 오른쪽 아래 "배경" 버튼에서 바로 고르게(다른 브라우저의 새 탭 꾸미기와 같은 자리).
@MainActor
enum NewTabBackground {
    private static var fileURL: URL {
        URL.applicationSupportDirectory.appending(path: "NewTabBackground.jpg")
    }

    /// 사진이 바뀔 때마다 올라가는 값. 화면은 이 값을 `@AppStorage`로 지켜보고 다시 그린다.
    static let versionKey = "newTab.backgroundVersion"
    /// 고른 배경: "" = 없음(예전에 사진을 골랐으면 사진), "photo", 또는 `Preset.id`.
    static let choiceKey = "newTab.backgroundChoice"

    private static var cache: (version: Int, image: UIImage?)?

    static func image(version: Int) -> UIImage? {
        guard version > 0 else { return nil }
        if let cache, cache.version == version { return cache.image }
        let image = (try? Data(contentsOf: fileURL)).flatMap(UIImage.init(data:))
        cache = (version, image)
        return image
    }

    /// 고른 사진을 화면 크기에 맞게 줄여 저장하고, `makeCurrent`면 배경으로 정한다. 실패하면 false.
    static func save(_ data: Data, makeCurrent: Bool = true) -> Bool {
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
        let next = UserDefaults.standard.integer(forKey: versionKey) + 1
        UserDefaults.standard.set(next, forKey: versionKey)
        if makeCurrent { UserDefaults.standard.set("photo", forKey: choiceKey) }
        return true
    }

    /// 저장한 사진만 지운다. 기본 배경을 쓰고 있었으면 그대로 둔다.
    static func removePhoto() {
        try? FileManager.default.removeItem(at: fileURL)
        UserDefaults.standard.set(0, forKey: versionKey)
        cache = nil
        let choice = UserDefaults.standard.string(forKey: choiceKey) ?? ""
        if choice == "photo" || choice.isEmpty { UserDefaults.standard.set("none", forKey: choiceKey) }
    }

    /// 배경 없음. 저장해 둔 사진도 지운다.
    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
        UserDefaults.standard.set(0, forKey: versionKey)
        UserDefaults.standard.set("", forKey: choiceKey)
        cache = nil
    }

    // MARK: - 기본 배경

    struct Preset: Identifiable, Equatable {
        enum Kind: Equatable {
            case color(Color)
            case gradient([Color])
            case art(String)
        }
        let id: String
        let name: String
        let kind: Kind
        /// 어두운 배경이면 새 탭 글자·카드를 어두운 모양으로.
        var isDark = false
        /// 일러스트 위쪽 빈 곳의 색(가로가 넓은 화면에서 그림 밖을 채운다).
        var fill: Color = .clear
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    static let colors: [Preset] = [
        Preset(id: "color.lavender", name: "라벤더", kind: .color(hex(0xEFE7FA))),
        Preset(id: "color.mint", name: "민트", kind: .color(hex(0xE3F1EA))),
        Preset(id: "color.night", name: "밤", kind: .color(hex(0x1C1C1E)), isDark: true),
    ]

    static let gradients: [Preset] = [
        Preset(id: "gradient.dawn", name: "새벽", kind: .gradient([hex(0xB9A3E6), hex(0xE7B8D6), hex(0xF7D9C4)])),
        Preset(id: "gradient.sea", name: "바다", kind: .gradient([hex(0x9AD0EC), hex(0xC8E6C9)])),
        Preset(id: "gradient.sunset", name: "노을", kind: .gradient([hex(0xFFB38A), hex(0xFF7E79)])),
        Preset(id: "gradient.violet", name: "보라밤", kind: .gradient([hex(0x2B2250), hex(0x5B3F96)]), isDark: true),
    ]

    static let illustrations: [Preset] = [
        Preset(id: "art.1", name: "발자국", kind: .art("Wallpaper-1"), fill: hex(0xFDF4E5)),
        Preset(id: "art.2", name: "낮잠", kind: .art("Wallpaper-2"), fill: hex(0xFBD5C2)),
        Preset(id: "art.3", name: "산책", kind: .art("Wallpaper-3"), fill: hex(0xE0F9E6)),
        Preset(id: "art.4", name: "언덕", kind: .art("Wallpaper-4"), fill: hex(0xFEF6CF)),
        Preset(id: "art.5", name: "별", kind: .art("Wallpaper-5"), fill: hex(0xE3D9FC)),
        Preset(id: "art.6", name: "종이비행기", kind: .art("Wallpaper-6"), fill: hex(0xC6E9FD)),
    ]

    static func preset(_ id: String) -> Preset? {
        (colors + gradients + illustrations).first { $0.id == id }
    }

    /// 지금 배경. 예전 버전에서 사진만 골라 둔 경우(choice 없음 + 사진 있음)는 사진으로 본다.
    enum Current: Equatable {
        case none, photo, preset(Preset)
    }

    static func current(choice: String, version: Int) -> Current {
        if choice == "photo" || (choice.isEmpty && version > 0) { return version > 0 ? .photo : .none }
        if let preset = preset(choice) { return .preset(preset) }
        return .none
    }
}

/// 배경 그리기(새 탭 페이지·고르기 칸 미리보기 공용).
struct NewTabBackgroundView: View {
    let current: NewTabBackground.Current
    var photoVersion = 0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch current {
        case .none:
            Color(.systemGroupedBackground)
        case .photo:
            if let image = NewTabBackground.image(version: photoVersion) {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        // 사진 위 글씨가 읽히도록 바탕색을 반투명하게 덮는다.
                        .overlay(Color(.systemGroupedBackground).opacity(colorScheme == .dark ? 0.55 : 0.45))
                }
            } else {
                Color(.systemGroupedBackground)
            }
        case .preset(let preset):
            switch preset.kind {
            case .color(let color):
                color
            case .gradient(let colors):
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            case .art(let name):
                // 그림은 아래쪽에 있다: 아래를 맞추고, 남는 위쪽은 그림 바탕색으로(가로가 넓은 iPad에서도 그림이 잘리지 않게).
                GeometryReader { proxy in
                    Image(name)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
                        .clipped()
                }
                .background(preset.fill)
            }
        }
    }
}

/// 배경 고르기: 새 탭의 "배경" 버튼(시트)과 설정 > 탭(화면)에서 같이 쓴다. 누르면 바로 적용된다.
struct NewTabBackgroundPicker: View {
    /// 시트로 띄웠을 때 "완료".
    var onDone: (() -> Void)?

    @AppStorage(NewTabBackground.versionKey) private var version = 0
    @AppStorage(NewTabBackground.choiceKey) private var choice = ""
    @State private var selection: PhotosPickerItem?
    @State private var isLoading = false
    @State private var failed = false

    private var current: NewTabBackground.Current { NewTabBackground.current(choice: choice, version: version) }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                header("기본")
                LazyVGrid(columns: columns, spacing: 22) {
                    // 사진은 남겨 두고 배경만 끈다("" 는 예전 버전의 사진 배경과 구분되지 않아 "none"으로 둔다).
                    tile(name: "없음", selected: current == .none) { Color(.systemGroupedBackground) } action: { choice = "none" }
                    ForEach(NewTabBackground.colors) { presetTile($0) }
                }
                header("그라데이션")
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(NewTabBackground.gradients) { presetTile($0) }
                }
                header("일러스트")
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(NewTabBackground.illustrations) { presetTile($0) }
                }
                header("내 사진")
                LazyVGrid(columns: columns, spacing: 22) {
                    if version > 0 {
                        tile(name: "고른 사진", selected: current == .photo) {
                            NewTabBackgroundView(current: .photo, photoVersion: version)
                        } action: { choice = "photo" }
                    }
                    PhotosPicker(selection: $selection, matching: .images) {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                                if isLoading { ProgressView() } else {
                                    Image(systemName: "photo.badge.plus")
                                        .font(.title3)
                                        .foregroundStyle(Color.tiptoeAccent)
                                }
                            }
                            .aspectRatio(3 / 4, contentMode: .fit)
                            Text(version > 0 ? "다른 사진" : "사진 고르기")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Text(failed ? "사진을 불러오지 못했어요. 다른 사진을 골라 주세요." : "고른 사진은 이 기기 안에만 저장돼요.")
                    .font(.footnote)
                    .foregroundStyle(failed ? .orange : .secondary)
                    .padding(.top, 4)
                if version > 0 {
                    Button("저장한 사진 지우기", role: .destructive) { NewTabBackground.removePhoto() }
                        .font(.subheadline)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("새 탭 배경")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료", action: onDone).fontWeight(.semibold)
                }
            }
        }
        .tint(Color.tiptoeAccent)
        .onChange(of: selection) { _, item in
            guard let item else { return }
            isLoading = true
            failed = false
            // 불러오는 사이 다른 배경을 고르면, 다 불러온 사진으로 다시 바꾸지 않는다(사진은 저장만).
            let choiceAtPick = choice
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                let makeCurrent = choice == choiceAtPick
                failed = !(data.map { NewTabBackground.save($0, makeCurrent: makeCurrent) } ?? false)
                isLoading = false
                selection = nil
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 14)
    }

    private func presetTile(_ preset: NewTabBackground.Preset) -> some View {
        tile(name: preset.name, selected: current == .preset(preset)) {
            NewTabBackgroundView(current: .preset(preset))
        } action: { choice = preset.id }
    }

    private func tile<Preview: View>(name: String, selected: Bool, @ViewBuilder preview: () -> Preview,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview()
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(selected ? Color.tiptoeAccent : Color.primary.opacity(0.08), lineWidth: selected ? 3 : 1)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(.white, Color.tiptoeAccent)
                                .padding(6)
                        }
                    }
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 설정 > 탭의 "배경" 칸: 지금 배경을 보여 주고 누르면 고르기 화면으로.
struct NewTabBackgroundSection: View {
    @AppStorage(NewTabBackground.versionKey) private var version = 0
    @AppStorage(NewTabBackground.choiceKey) private var choice = ""

    var body: some View {
        Section {
            NavigationLink {
                NewTabBackgroundPicker()
            } label: {
                LabeledContent {
                    Text(label)
                } label: {
                    Label("배경", systemImage: "photo")
                }
            }
        } footer: {
            Text("새 탭 오른쪽 아래 \"배경\" 버튼에서도 바꿀 수 있어요.")
        }
    }

    private var label: String {
        switch NewTabBackground.current(choice: choice, version: version) {
        case .none: "없음"
        case .photo: "내 사진"
        case .preset(let preset): preset.name
        }
    }
}
