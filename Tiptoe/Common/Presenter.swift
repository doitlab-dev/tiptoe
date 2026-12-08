import UIKit

/// 웹페이지가 띄우는 대화상자(alert·confirm·prompt, 로그인 창)나 공유 시트처럼
/// SwiftUI 상태 밖에서 바로 띄워야 하는 UIKit 화면을, 지금 맨 위에 있는 화면 위에 띄운다.
@MainActor
enum Presenter {
    static var topViewController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    static func present(_ controller: UIViewController) -> Bool {
        guard let top = topViewController else {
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
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let alert = UIAlertController(title: siteTitle(host), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in done.resume() })
            if !present(alert) { done.resume() }
        }
    }

    static func confirm(message: String, host: String?) async -> Bool {
        await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let alert = UIAlertController(title: siteTitle(host), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in done.resume(returning: true) })
            if !present(alert) { done.resume(returning: false) }
        }
    }

    static func prompt(message: String, defaultText: String?, host: String?) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            let alert = UIAlertController(title: siteTitle(host), message: message, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "확인", style: .default) { [weak alert] _ in
                done.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            if !present(alert) { done.resume(returning: nil) }
        }
    }

    /// HTTP 기본 인증(공유기·내부 서버 관리 화면 등) 로그인 창.
    static func login(host: String, realm: String?) async -> (user: String, password: String)? {
        await withCheckedContinuation { (done: CheckedContinuation<(user: String, password: String)?, Never>) in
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
            if !present(alert) { done.resume(returning: nil) }
        }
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
