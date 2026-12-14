import UIKit

/// 웹페이지가 띄우는 대화상자(alert·confirm·prompt, 로그인 창)나 공유 시트처럼
/// SwiftUI 상태 밖에서 바로 띄워야 하는 UIKit 화면을, 지금 맨 위에 있는 화면 위에 띄운다.
@MainActor
enum Presenter {
    static var topViewController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // 잠금 창 위에는 띄우지 않는다(잠긴 동안 웹페이지 알림·공유 시트가 보이지 않게, 12/10 보안 리포트 M13).
        let windows = scenes.flatMap(\.windows).filter { !AppLockWindow.isLockWindow($0) }
        let window = windows.first(where: \.isKeyWindow) ?? windows.first(where: { !$0.isHidden }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    static func present(_ controller: UIViewController) -> Bool {
        // 잠긴 동안에는 띄우지 않는다(공유 시트 등). 기다려야 하는 것은 presentWhenReady를 쓴다.
        guard !AppLockWindow.isShowing, let top = topViewController else {
            #if DEBUG
            NSLog("[Presenter] no top view controller")
            #endif
            return false
        }
        #if DEBUG
        NSLog("[Presenter] presenting %@ on %@", String(describing: type(of: controller)), String(describing: type(of: top)))
        #endif
        if let popover = controller.popoverPresentationController {
            // iPad: 화면 가운데 아래에서 띄운다.
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 80, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
        return true
    }

    /// 다른 창이 닫히는 중이면 끝날 때까지(최대 3초) 기다렸다가 띄우고, 실제로 화면에 올라갔는지 확인한다.
    /// 웹페이지가 alert·confirm을 연달아 부르거나 시트가 닫히는 중에 부르면 UIKit이 조용히 거절해, 답을 기다리던
    /// 웹페이지(탭)가 영영 멈췄다(12/8 리뷰). 못 띄우면 false → 호출한 쪽이 취소로 답한다.
    static func presentWhenReady(_ controller: UIViewController) async -> Bool {
        // 잠금이 풀릴 때까지 기다린다(웹페이지는 그동안 답을 기다린다).
        while AppLockWindow.isShowing { try? await Task.sleep(for: .milliseconds(300)) }
        for _ in 0..<30 {
            guard let top = topViewController else { return false }
            if top.presentedViewController == nil, !top.isBeingDismissed, !top.isBeingPresented { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard present(controller) else { return false }
        try? await Task.sleep(for: .milliseconds(300))
        return controller.presentingViewController != nil
    }

    /// 공유 시트 (링크 길게 누르기 > 공유 등).
    static func share(_ items: [Any]) {
        _ = present(UIActivityViewController(activityItems: items, applicationActivities: nil))
    }

    /// 웹페이지 대화상자의 제목: 어느 사이트가 띄웠는지 보여 준다 (다른 사이트를 사칭하지 못하게).
    static func siteTitle(_ host: String?) -> String {
        guard let host, !host.isEmpty else { return "이 페이지의 메시지" }
        return "\(host)의 메시지"
    }

    static func alert(message: String, host: String?) async {
        await withCheckedContinuation { (raw: CheckedContinuation<Void, Never>) in
            let done = ResumeOnce(raw)
            let alert = UIAlertController(title: siteTitle(host), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in done.resume(returning: ()) })
            Task { if await !presentWhenReady(alert) { done.resume(returning: ()) } }
        }
    }

    static func confirm(message: String, host: String?) async -> Bool {
        await withCheckedContinuation { (raw: CheckedContinuation<Bool, Never>) in
            let done = ResumeOnce(raw)
            let alert = UIAlertController(title: siteTitle(host), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in done.resume(returning: true) })
            Task { if await !presentWhenReady(alert) { done.resume(returning: false) } }
        }
    }

    static func prompt(message: String, defaultText: String?, host: String?) async -> String? {
        await withCheckedContinuation { (raw: CheckedContinuation<String?, Never>) in
            let done = ResumeOnce(raw)
            let alert = UIAlertController(title: siteTitle(host), message: message, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "확인", style: .default) { [weak alert] _ in
                done.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            Task { if await !presentWhenReady(alert) { done.resume(returning: nil) } }
        }
    }

    /// 버튼 여러 개 중 하나를 고르게 한다(마지막 버튼은 취소). 고른 버튼 번호, 취소면 nil.
    static func choose(title: String, message: String, buttons: [String]) async -> Int? {
        await withCheckedContinuation { (raw: CheckedContinuation<Int?, Never>) in
            let done = ResumeOnce(raw)
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            for (index, button) in buttons.enumerated() {
                alert.addAction(UIAlertAction(title: button, style: .default) { _ in done.resume(returning: index) })
            }
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: nil) })
            Task { if await !presentWhenReady(alert) { done.resume(returning: nil) } }
        }
    }

    /// HTTP 기본 인증(공유기·내부 서버 관리 화면 등) 로그인 창.
    static func login(host: String, realm: String?) async -> (user: String, password: String)? {
        await withCheckedContinuation { (raw: CheckedContinuation<(user: String, password: String)?, Never>) in
            let done = ResumeOnce(raw)
            var message = "\(host)에 로그인해야 해요."
            if let realm, !realm.isEmpty { message += "\n\(realm)" }
            let alert = UIAlertController(title: "로그인", message: message, preferredStyle: .alert)
            alert.addTextField { $0.placeholder = "사용자 이름"; $0.textContentType = .username; $0.autocapitalizationType = .none }
            alert.addTextField { $0.placeholder = "암호"; $0.textContentType = .password; $0.isSecureTextEntry = true }
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "로그인", style: .default) { [weak alert] _ in
                let fields = alert?.textFields ?? []
                done.resume(returning: (fields.first?.text ?? "", fields.last?.text ?? ""))
            })
            Task { if await !presentWhenReady(alert) { done.resume(returning: nil) } }
        }
    }
}

/// continuation을 한 번만 이어 준다. 대화상자 버튼(사용자)과 "띄우지 못함"(presentWhenReady) 두 곳에서 부를 수 있어
/// 두 번 이어 주면 앱이 죽는다(버튼을 0.3초 안에 누른 경우, 12/9 재리뷰).
@MainActor
final class ResumeOnce<T: Sendable> {
    private var continuation: CheckedContinuation<T, Never>?
    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }
    func resume(returning value: T) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

/// 앱 전환 화면(멀티태스킹)에 시크릿 탭 내용이 찍히지 않게 창 전체를 가린다.
@MainActor
enum PrivacyCover {
    private static weak var cover: UIView?

    static func show() {
        guard cover == nil,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        let view = UIView(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = .black
        let icon = UIImageView(image: UIImage(named: "TiptoeSymbol"))
        icon.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72),
        ])
        window.addSubview(view)
        cover = view
    }

    static func hide() {
        cover?.removeFromSuperview()
    }
}
