import SwiftUI
import UIKit

extension View {
    /// iOS 26+는 Liquid Glass, 그 이전은 반투명 머티리얼로 대체.
    @ViewBuilder
    func tiptoeGlass<S: Shape>(in shape: S, interactive: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.35), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        }
    }
}

/// 바 안의 아이콘 버튼 (44pt 터치 영역).
struct BarIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 46)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.45 : 1)
    }
}

/// 파비콘이 없을 때 쓰는 글자 타일 색. 같은 도메인은 항상 같은 색.
enum LetterTilePalette {
    private static let pairs: [(bg: Color, fg: Color)] = [
        (Color(red: 0.17, green: 0.37, blue: 0.25), .white),
        (Color(red: 0.91, green: 0.93, blue: 0.96), Color(red: 0.17, green: 0.35, blue: 0.62)),
        (Color(red: 1.00, green: 0.95, blue: 0.88), Color(red: 0.71, green: 0.33, blue: 0.04)),
        (Color(red: 0.36, green: 0.24, blue: 0.77), .white),
        (Color(red: 0.99, green: 0.89, blue: 0.93), Color(red: 0.68, green: 0.08, blue: 0.34)),
        (Color(red: 0.89, green: 0.95, blue: 0.99), Color(red: 0.08, green: 0.40, blue: 0.75)),
        (Color(red: 0.11, green: 0.11, blue: 0.12), .white),
        (Color(red: 0.89, green: 0.95, blue: 0.90), Color(red: 0.12, green: 0.48, blue: 0.23)),
    ]

    static func colors(for host: String?) -> (bg: Color, fg: Color) {
        let key = (host ?? "").replacingOccurrences(of: "www.", with: "")
        // hashValue는 실행마다 바뀌므로 직접 계산한다.
        let sum = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return pairs[sum % pairs.count]
    }
}

extension Color {
    /// Tiptoe 퍼플 (라이트 #7A4CC2, 다크 #B794F6). 전역 accent 설정에 기대지 않고 에셋을 직접 읽는다.
    static let tiptoeAccent = Color("AccentColor")
    /// 보호·안전 상태 (라이트 #1A7F6B, 다크 #4FD1B0). 브랜드 색(보라)과 역할을 나눈다.
    static let tiptoeSafe = Color("SafeColor")
}

extension ShapeStyle where Self == Color {
    static var tiptoeAccent: Color { Color.tiptoeAccent }
}

/// 창 전체의 라이트/다크를 정한다. `.unspecified`는 시스템 설정을 따른다.
@MainActor
enum WindowAppearance {
    static func apply(_ style: UIUserInterfaceStyle) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}
