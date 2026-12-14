import SwiftUI

/// 목록형 탭 줄. 왼쪽으로 밀면 그 자리에 멈추고 뒤에 동그란 버튼(그룹·닫기)이 드러난다(메신저 채팅 목록처럼).
/// - 한 번에 한 줄만 열린다(`openID`). 열린 줄을 누르거나 오른쪽으로 밀면 닫힌다.
/// - "그룹"은 그룹이 있을 때만 보이고, 누르면 그룹 목록 팝오버를 띄운다.
/// - 닫을 때는 줄을 흐리게 하며 높이를 접은 뒤 실제로 지운다(아래 줄이 부드럽게 올라오게).
///   버튼·탭 가림막은 항상 붙여 두고 투명도·히트 테스트로만 바꾼다(터치 중 뷰를 붙이고 떼지 않음, CLAUDE.md).
struct SwipeActionRow<Content: View, Picker: View>: View {
    let id: UUID
    @Binding var openID: UUID?
    let showsGroupAction: Bool
    let onClose: () -> Void
    /// 밀기 중·직후에 줄 안의 버튼(탭 열기)이 눌리지 않게 알린다.
    var gate: SwipeGate? = nil
    /// 줄 내용. 인자로 받는 `close`를 줄 안의 X 버튼에 연결하면 같은 접힘 애니메이션으로 닫힌다.
    @ViewBuilder let content: (_ close: @escaping () -> Void) -> Content
    /// 그룹 팝오버 내용. 인자로 받는 `dismiss`를 부르면 팝오버가 닫힌다.
    @ViewBuilder let groupPicker: (_ dismiss: @escaping () -> Void) -> Picker

    @State private var offset: CGFloat = 0
    /// 가로 밀기로 인정된 제스처의 시작 위치. nil = 아직 가로 밀기가 아님(세로 스크롤 중 대각선 이동 무시).
    @State private var dragStart: CGFloat?
    /// 이번 손동작이 세로(스크롤)로 판정됐으면 손을 뗄 때까지 가로 밀기로 바꾸지 않는다.
    @State private var isVerticalDrag = false
    @State private var rowHeight: CGFloat = 0
    /// 닫는 중에만 값이 생긴다: 지금 높이로 고정했다가 0으로 줄인다.
    @State private var pinnedHeight: CGFloat?
    @State private var isRemoving = false
    @State private var isFaded = false
    @State private var showsPicker = false
    @GestureState private var isTouching = false

    private let buttonSize: CGFloat = 46
    private let buttonSpacing: CGFloat = 8
    private let edgeInset: CGFloat = 10

    private var isOpen: Bool { openID == id && !isRemoving }
    private var revealWidth: CGFloat {
        let count: CGFloat = showsGroupAction ? 2 : 1
        return count * buttonSize + (count - 1) * buttonSpacing + edgeInset * 2
    }

    var body: some View {
        content(removeAnimated)
            .overlay {
                // 열린 줄을 누르면 탭을 열지 않고 줄만 닫는다.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { setOpen(false) }
                    .allowsHitTesting(isOpen)
            }
            .offset(x: offset)
            .opacity(isFaded ? 0 : 1)
            .background(alignment: .trailing) { actionButtons }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if pinnedHeight == nil { rowHeight = height }
            }
            .frame(height: pinnedHeight, alignment: .top)
            .clipped()
            // 접히는 중에는 제목 등을 눌러도 반응하지 않게 한다(탭을 연 뒤 뒤늦게 닫히는 것 방지).
            .allowsHitTesting(!isRemoving)
            .simultaneousGesture(swipe)
            .onChange(of: isTouching) { _, touching in
                guard !touching else { return }
                isVerticalDrag = false
                if dragStart != nil { gate?.swipeEnded() }
                // 스크롤 등에 제스처를 뺏겨 onEnded가 오지 않은 경우: 닫힌 상태로 되돌린다.
                guard dragStart != nil else { return }
                dragStart = nil
                setOpen(false)
            }
            // 검색·접기로 줄이 다시 만들어지면 offset은 0인데 열림 표시만 남아 첫 탭을 가로채지 않게 한다.
            .onAppear { if openID == id { openID = nil } }
            .onDisappear {
                if openID == id { openID = nil }
                if dragStart != nil { dragStart = nil; gate?.swipeEnded() }
            }
            .onChange(of: openID) { _, newID in
                // 밖에서 열어 달라고 한 경우(DEBUG -swipeOpen 화면 확인용).
                if newID == id, offset == 0, dragStart == nil, !isRemoving {
                    withAnimation(.snappy(duration: 0.25)) { offset = -revealWidth }
                    return
                }
                // 다른 줄이 열리면 이 줄은 닫는다.
                guard newID != id, offset != 0, !isRemoving else { return }
                withAnimation(.snappy(duration: 0.25)) { offset = 0 }
            }
            .onChange(of: showsPicker) { _, shown in
                if !shown { setOpen(false) }
            }
            .onChange(of: showsGroupAction) {
                // 열린 채로 그룹이 생기거나 없어지면 버튼 너비에 맞춘다.
                if isOpen { withAnimation(.snappy(duration: 0.25)) { offset = -revealWidth } }
            }
            .accessibilityActions {
                Button("탭 닫기") { removeAnimated() }
                if showsGroupAction {
                    Button("그룹으로 이동") {
                        // 팝오버가 버튼을 가리키도록 줄을 먼저 연다.
                        setOpen(true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showsPicker = true }
                    }
                }
            }
    }

    // MARK: - 버튼

    private var actionButtons: some View {
        let progress = min(1, max(0, -offset / revealWidth))
        return HStack(spacing: buttonSpacing) {
            if showsGroupAction {
                circleButton("그룹", tint: Color.tiptoeAccent) { showsPicker = true }
                    .popover(isPresented: $showsPicker, arrowEdge: .top) {
                        groupPicker { showsPicker = false }
                            .presentationCompactAdaptation(.popover)
                    }
            }
            circleButton("닫기", tint: .red) { removeAnimated() }
        }
        .padding(.horizontal, edgeInset)
        .opacity(isFaded ? 0 : progress)
        .scaleEffect(0.6 + 0.4 * progress, anchor: .trailing)
        .allowsHitTesting(isOpen)
        .accessibilityHidden(true)
    }

    private func circleButton(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: buttonSize, height: buttonSize)
                .background(tint, in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 제스처

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                guard !isRemoving, !isVerticalDrag else { return }
                let dx = value.translation.width
                if dragStart == nil {
                    // 첫 판정에서 방향을 정하고 바꾸지 않는다(세로 스크롤 중에 꺾어도 줄이 열리지 않게).
                    guard abs(dx) > abs(value.translation.height) * 1.3, dx < 0 || isOpen else {
                        isVerticalDrag = true
                        return
                    }
                    dragStart = offset
                    if !isOpen, openID != nil { openID = nil }
                }
                gate?.swipeChanged()
                let raw = (dragStart ?? 0) + dx
                // 버튼 너비를 넘어서면 고무줄처럼 덜 따라온다.
                offset = raw < -revealWidth ? -revealWidth + (raw + revealWidth) * 0.25 : min(0, raw)
            }
            .onEnded { value in
                isVerticalDrag = false
                guard let start = dragStart, !isRemoving else { return }
                dragStart = nil
                gate?.swipeEnded()
                setOpen(start + value.predictedEndTranslation.width < -revealWidth / 2)
            }
    }

    private func setOpen(_ open: Bool) {
        guard !isRemoving else { return }
        withAnimation(.smooth(duration: 0.38)) { offset = open ? -revealWidth : 0 }
        if open {
            openID = id
        } else if openID == id {
            openID = nil
        }
    }

    // MARK: - 닫기

    private func removeAnimated() {
        guard !isRemoving else { return }
        isRemoving = true
        if openID == id { openID = nil }
        pinnedHeight = rowHeight
        // 고정한 높이가 먼저 그려진 뒤에 줄여야 애니메이션이 걸린다(같은 프레임에 합쳐지지 않게 한 프레임 넘겨서).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(.easeInOut(duration: 0.32)) {
                isFaded = true
                pinnedHeight = 0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                onClose()
                // 사라지는 애니메이션 중에 실행 취소로 같은 탭(같은 id)이 돌아오면 이 뷰 상태가 재사용될 수 있다.
                // 퇴장 애니메이션이 끝난 뒤 원래대로 돌려 둔다(이미 사라졌으면 아무 영향 없음).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { resetAfterRemoval() }
            }
        }
    }

    private func resetAfterRemoval() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            offset = 0
            pinnedHeight = nil
            isFaded = false
            isRemoving = false
        }
    }
}
