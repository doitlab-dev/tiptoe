import SwiftUI

/// 탭 카드(카드형)를 왼쪽으로 밀면 카드가 옆으로 비켜나고, 카드 자리 밑에 깔린 "그룹"·빨간 "닫기" 칸이 드러난다(목록형 줄과 같은 방식, 12/1 사용자 요청).
/// 버튼을 눌러야 닫힌다(밀기만으로는 닫지 않음: 밀다가 탭이 열리거나 실수로 닫히는 것 방지, 11/30 사용자 피드백).
/// - 한 번에 카드 하나만 열린다(`openID`). 비켜난 카드를 누르거나 오른쪽으로 밀면 원래대로.
/// - 빨간 칸은 카드 자리 안에서만 보이게 잘라 옆 카드를 가리지 않는다.
/// - 버튼·가림막은 항상 붙여 두고 투명도·히트 테스트로만 바꾼다(터치 중 뷰를 붙이고 떼지 않음, CLAUDE.md).
/// 목록형은 `SwipeActionRow`.
struct SwipeToRevealClose<Picker: View>: ViewModifier {
    let id: UUID
    @Binding var openID: UUID?
    var gate: SwipeGate?
    /// 빨간 칸 높이(카드의 미리보기 그림 높이). nil이면 전체 높이. 아래 제목 줄 뒤까지 빨갛게 깔리지 않게.
    var revealHeight: CGFloat?
    /// "그룹" 버튼을 닫기 옆에 둘지(시크릿 탭은 그룹이 없다). 12/14 사용자 요청: 묶기는 밀기 버튼으로.
    var showsGroupAction = false
    let onClose: () -> Void
    /// 그룹 팝오버 내용. 인자로 받는 `dismiss`를 부르면 팝오버가 닫힌다.
    @ViewBuilder var groupPicker: (_ dismiss: @escaping () -> Void) -> Picker

    @State private var showsPicker = false
    /// 카드가 비켜난 거리(음수).
    @State private var offset: CGFloat = 0
    /// 가로 밀기로 인정된 제스처의 시작 위치. nil = 아직 가로 밀기가 아님.
    @State private var dragStart: CGFloat?
    /// 이번 손동작이 세로(스크롤)로 판정됐으면 손을 뗄 때까지 가로 밀기로 바꾸지 않는다.
    @State private var isVerticalDrag = false
    @State private var isClosing = false
    @GestureState private var isTouching = false

    /// 이만큼 밀면 버튼 칸이 다 드러난다. 그룹 버튼은 닫기 위에 쌓는다(카드가 좁아 옆으로 두면 카드가 다 밀려난다).
    private let revealDistance: CGFloat = 84

    private var isOpen: Bool { openID == id && !isClosing }
    private var progress: CGFloat { min(1, max(0, -offset / revealDistance)) }

    func body(content: Content) -> some View {
        ZStack(alignment: .topTrailing) {
            closeBackground
                .frame(height: revealHeight)
            content
                .offset(x: offset)
                .overlay {
                    // 열려 있을 때 비켜난 카드를 누르면 탭을 열지 않고 접기만 한다.
                    Color.clear
                        .contentShape(Rectangle())
                        .offset(x: offset)
                        .onTapGesture { setOpen(false) }
                        .allowsHitTesting(isOpen)
                }
        }
        // 빨간 칸·밀린 카드가 카드 자리 밖(옆 카드)으로 나가지 않게 자른다. 왼쪽(카드가 밀려가는 쪽)은 항상 자리 끝에서,
        // 나머지는 그림자가 잘리지 않게 조금 넉넉히(복귀 애니메이션 중 잘림 경계가 튀지 않게 고정, 12/3 리뷰).
        .clipShape(SlotClip())
        .opacity(isClosing ? 0 : 1)
        .scaleEffect(isClosing ? 0.85 : 1)
        .allowsHitTesting(!isClosing)
        .simultaneousGesture(swipe)
        .onChange(of: isTouching) { _, touching in
            guard !touching else { return }
            isVerticalDrag = false
            // 스크롤 등에 제스처를 뺏겨 onEnded가 오지 않은 경우: 닫힌 상태로 되돌린다.
            guard dragStart != nil else { return }
            dragStart = nil
            gate?.swipeEnded()
            setOpen(false)
        }
        .onAppear { if openID == id { openID = nil } }
        .onDisappear {
            if openID == id { openID = nil }
            if dragStart != nil { dragStart = nil; gate?.swipeEnded() }
        }
        .onChange(of: openID) { _, newID in
            guard !isClosing else { return }
            if newID == id, offset == 0, dragStart == nil {
                // 밖에서 열어 달라고 한 경우(DEBUG 화면 확인용 등).
                withAnimation(.smooth(duration: 0.38)) { offset = -revealDistance }
            } else if newID != id, offset != 0 {
                withAnimation(.smooth(duration: 0.3)) { offset = 0 }
            }
        }
        // 그룹을 고르거나 팝오버를 닫으면 카드를 제자리로.
        .onChange(of: showsPicker) { _, shown in
            if !shown { setOpen(false) }
        }
        .accessibilityAction(named: "탭 닫기", closeAnimated)
        .accessibilityActions {
            if showsGroupAction {
                Button("그룹으로 이동") {
                    // 팝오버가 버튼을 가리키도록 카드를 먼저 비킨다.
                    setOpen(true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showsPicker = true }
                }
            }
        }
    }

    /// 카드 밑에 깔린 빨간 칸. 오른쪽 끝에 "닫기".
    private var closeBackground: some View {
        // 그룹 버튼이 있으면 위 절반은 보라, 아래는 빨강(더 당겨도 그룹 칸 옆으로 빨간 띠가 비치지 않게).
        VStack(spacing: 0) {
            if showsGroupAction { Color.tiptoeAccent }
            Color.red
        }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .trailing) {
                VStack(spacing: 0) {
                    if showsGroupAction {
                        actionButton("그룹", systemImage: "folder") { showsPicker = true }
                            .popover(isPresented: $showsPicker, arrowEdge: .top) {
                                groupPicker { showsPicker = false }
                                    .presentationCompactAdaptation(.popover)
                            }
                    }
                    actionButton("닫기", systemImage: "xmark", action: closeAnimated)
                }
                .opacity(progress)
                .allowsHitTesting(isOpen)
            }
            // 카드 모서리 틈으로 빨간색이 비치지 않게 밀 때만 보인다.
            .opacity(offset < 0 ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .bold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(width: revealDistance)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                guard !isClosing, !isVerticalDrag else { return }
                let dx = value.translation.width
                if dragStart == nil {
                    // 첫 판정에서 방향을 정하고 바꾸지 않는다(세로 스크롤 중에 꺾어도 열리지 않게).
                    guard abs(dx) > abs(value.translation.height) * 1.3, dx < 0 || isOpen else {
                        isVerticalDrag = true
                        return
                    }
                    dragStart = offset
                    if !isOpen, openID != nil { openID = nil }
                }
                gate?.swipeChanged()
                let raw = (dragStart ?? 0) + dx
                // 다 드러난 뒤로는 조금만 더 따라간다(고무줄).
                offset = raw < -revealDistance ? -revealDistance + (raw + revealDistance) * 0.25 : min(0, raw)
            }
            .onEnded { value in
                isVerticalDrag = false
                guard let start = dragStart, !isClosing else { return }
                dragStart = nil
                gate?.swipeEnded()
                setOpen(start + value.predictedEndTranslation.width < -revealDistance / 2)
            }
    }

    private func setOpen(_ open: Bool) {
        guard !isClosing else { return }
        withAnimation(.smooth(duration: 0.38)) { offset = open ? -revealDistance : 0 }
        if open {
            openID = id
        } else if openID == id {
            openID = nil
        }
    }

    private func closeAnimated() {
        guard !isClosing else { return }
        if openID == id { openID = nil }
        let duration = 0.28
        withAnimation(.easeOut(duration: duration)) { isClosing = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            onClose()
            // 실행 취소로 같은 탭이 돌아와 이 뷰 상태가 재사용돼도 빈 칸으로 남지 않게 되돌린다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    offset = 0
                    isClosing = false
                }
            }
        }
    }
}

/// 왼쪽은 자리 끝, 위·아래·오른쪽은 6pt 넉넉한 잘림 모양.
private struct SlotClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - 6, width: rect.width + 6, height: rect.height + 12))
    }
}

extension View {
    func swipeToRevealClose<Picker: View>(id: UUID, openID: Binding<UUID?>, gate: SwipeGate?, revealHeight: CGFloat? = nil,
                                          showsGroupAction: Bool = false, onClose: @escaping () -> Void,
                                          @ViewBuilder groupPicker: @escaping (_ dismiss: @escaping () -> Void) -> Picker) -> some View {
        modifier(SwipeToRevealClose(id: id, openID: openID, gate: gate, revealHeight: revealHeight,
                                    showsGroupAction: showsGroupAction, onClose: onClose, groupPicker: groupPicker))
    }

    func swipeToRevealClose(id: UUID, openID: Binding<UUID?>, gate: SwipeGate?, revealHeight: CGFloat? = nil,
                            onClose: @escaping () -> Void) -> some View {
        swipeToRevealClose(id: id, openID: openID, gate: gate, revealHeight: revealHeight, onClose: onClose) { _ in EmptyView() }
    }
}
