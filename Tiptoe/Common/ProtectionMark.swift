import SwiftUI

/// 보호 표시: Tiptoe 발자국. 방패 같은 흔한 기호 대신 브랜드 모양으로 보호 상태를 보여 준다.
/// 꺼져 있으면 회색 발자국에 사선을 긋는다.
struct ProtectionMark: View {
    var isOn: Bool = true
    var size: CGFloat = 18
    var color: Color = .tiptoeAccent

    var body: some View {
        Image("ProtectionMark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(isOn ? color : Color.secondary)
            .overlay {
                if !isOn {
                    Capsule()
                        .fill(Color.secondary)
                        .frame(width: size * 1.25, height: max(1.5, size * 0.09))
                        .rotationEffect(.degrees(-45))
                }
            }
            .accessibilityHidden(true)
    }
}
