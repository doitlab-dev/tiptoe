import SwiftUI

/// "탭을 닫았어요 · 실행 취소" 알약. 5초 뒤 사라진다. 다운로드 완료 안내("받았어요 · 열기")에도 쓴다.
struct UndoToast: View {
    let store: TabStore

    var body: some View {
        if let offer = store.undoOffer {
            HStack(spacing: 12) {
                Text(offer.message)
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                if let title = offer.actionTitle {
                    Button(title) {
                        withAnimation(.snappy) { store.performUndo() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tiptoeAccent)
                    .fixedSize()
                    .frame(minHeight: 44)
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 14)
            .frame(minHeight: 52)
            .tiptoeGlass(in: Capsule(), interactive: false)
            .padding(.horizontal, 10)
            .accessibilityElement(children: .combine)
        }
    }
}
