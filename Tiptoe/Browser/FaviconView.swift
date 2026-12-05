import SwiftUI

/// 사이트 아이콘. 파비콘이 없으면 도메인 첫 글자 타일로 대신한다.
/// 주소창·탭 목록·북마크에서 같이 쓴다.
struct FaviconView: View {
    let image: UIImage?
    let host: String?
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                let colors = LetterTilePalette.colors(for: host)
                Text(initial)
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(colors.fg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(colors.bg)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
        .accessibilityHidden(true)
    }

    private var initial: String {
        let name = (host ?? "").replacingOccurrences(of: "www.", with: "")
        return name.first.map { String($0).uppercased() } ?? "·"
    }
}
