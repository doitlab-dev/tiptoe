import SwiftUI

/// 요소 숨기기 모드에서 바 위에 뜨는 카드: 안내 → 범위 조절 → 숨기기.
struct ElementPickerPanel: View {
    let tab: BrowserTab
    @State private var level: Double = 0
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let selection = tab.pickSelection {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.dashed")
                        .foregroundStyle(Color.tiptoeAccent)
                    Text(selection.label)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("다른 곳을 눌러 다시 고르기")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if selection.count > 1 {
                    HStack(spacing: 10) {
                        Text("작게").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $level, in: 0...Double(selection.count - 1), step: 1)
                            .tint(Color.tiptoeAccent)
                            .accessibilityLabel("숨길 범위")
                        Text("크게").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "hand.tap")
                        .font(.title3)
                        .foregroundStyle(Color.tiptoeAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("숨길 영역을 눌러 주세요")
                            .font(.subheadline.weight(.semibold))
                        Text("광고나 배너를 누르면 보라색으로 표시돼요. 이 사이트에서는 계속 숨겨져요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    tab.cancelPicking()
                } label: {
                    Text("취소")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                Button {
                    isSaving = true
                    Task {
                        await tab.commitPick()
                        isSaving = false
                    }
                } label: {
                    Text("숨기기")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.tiptoeAccent.opacity(tab.pickSelection == nil ? 0.4 : 1), in: Capsule())
                }
                .disabled(tab.pickSelection == nil || isSaving)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
        }
        .padding(14)
        .tiptoeGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 10)
        .onChange(of: tab.pickSelection?.level) { _, new in
            if let new, Double(new) != level { level = Double(new) }
        }
        .onChange(of: level) { _, new in
            if Int(new) != tab.pickSelection?.level { tab.setPickLevel(Int(new)) }
        }
    }
}
