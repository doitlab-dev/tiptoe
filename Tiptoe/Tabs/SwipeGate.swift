import Foundation

/// 밀기 제스처가 끝난 직후의 누르기를 무시하기 위한 표시.
///
/// 줄·카드를 밀다가 손을 떼면, 손가락 아래에 있던 "탭 열기" 버튼까지 눌린 것으로 처리돼
/// 닫기 버튼 대신 탭이 열려 버렸다(빌드 31 실기기). 밀기가 시작되면 표시하고, 끝나고 잠깐 동안 누르기를 무시한다.
/// 매 프레임 갱신되므로 관찰 대상(@State 값)으로 두지 않는다(탭 화면 전체가 다시 그려지지 않게).
final class SwipeGate {
    private var blockedUntil = Date.distantPast

    /// 밀기가 진행 중일 때 호출(매 프레임): 잠깐씩 연장한다.
    /// 끝 알림 없이 화면이 사라져도 영원히 막히지 않게 무기한으로 막지 않는다(12/1 리뷰).
    func swipeChanged() { blockedUntil = Date().addingTimeInterval(0.6) }

    /// 밀기가 끝났을 때 호출: 손을 뗀 뒤 잠깐 더 막는다.
    func swipeEnded() { blockedUntil = Date().addingTimeInterval(0.4) }

    var allowsTap: Bool { Date() >= blockedUntil }
}
