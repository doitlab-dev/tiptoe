import SwiftUI

/// "탭을 닫았어요 · 실행 취소" 알약. 5초 뒤 사라진다. 다운로드 완료 안내("받았어요 · 열기")·주소 복사 안내에도 쓴다.
/// 크기는 스크롤할 때 줄어든 주소 알약(34pt)과 같게, 글자 길이만큼만 가운데에 띄운다
/// (12/16 사용자: 주소창만 한 크기라 너무 큼).
struct UndoToast: View {
    let store: TabStore

    var body: some View {
        if let offer = store.undoOffer {
            HStack(spacing: 10) {
                Text(offer.message)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let title = offer.actionTitle {
                    Button(title) {
                        withAnimation(.snappy) { store.performUndo() }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.tiptoeAccent)
                    .fixedSize()
                    // 알약은 작아도 누르는 범위는 넉넉하게.
                    .contentShape(Rectangle().inset(by: -10))
                }
            }
            .padding(.horizontal, 16)
            // 큰 글씨(손쉬운 사용)에서는 늘어나게 최소 높이로.
            .frame(minHeight: BrowserScreen.pillHeight)
            .tiptoeGlass(in: Capsule(), interactive: false)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .accessibilityElement(children: .combine)
        }
    }
}
