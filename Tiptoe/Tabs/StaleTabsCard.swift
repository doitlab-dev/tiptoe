import SwiftUI

/// 앱을 열 때 바 위에 뜨는 "오래 안 본 탭 정리" 카드.
struct StaleTabsCard: View {
    let store: TabStore
    let count: Int
    @Environment(LibraryStore.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.title2)
                    .foregroundStyle(Color.tiptoeAccent)
                    .frame(width: 44, height: 44)
                    .background(Color.tiptoeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(StaleTabThreshold.current.phrase) 안 본 탭이 \(count)개 있어요")
                        .font(.body.weight(.semibold))
                    Text("정리하면 탭 화면이 가벼워져요")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy) { store.dismissStaleSuggestion() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color(.tertiarySystemFill), in: Circle())
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("나중에")
                .padding(.top, -6)
                .padding(.trailing, -8)
            }

            HStack(spacing: 8) {
                action("닫기") { store.closeStaleTabs() }
                action("그룹으로 묶기") { store.groupStaleTabs() }
                action("보관") { store.archiveStaleTabs(into: library) }
            }
        }
        .padding(18)
        .tiptoeGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
    }

    private func action(_ title: String, perform: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { perform() }
        } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }
}
