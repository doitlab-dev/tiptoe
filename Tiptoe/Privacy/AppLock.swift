import LocalAuthentication
import Observation
import SwiftUI

/// 앱 잠금(Face ID·Touch ID, 안 되면 기기 암호). 설정 > 개인정보 > 앱 잠금.
/// - 앱 전체: 앱을 내렸다가 다시 열면 잠금을 풀어야 한다.
/// - 시크릿 탭만: 앱을 내린 뒤 시크릿 탭으로 돌아오거나 시크릿 모드로 들어갈 때만 묻는다.
enum AppLockMode: String, CaseIterable, Identifiable {
    case off, privateOnly, whole
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: "끔"
        case .privateOnly: "시크릿 탭만"
        case .whole: "앱 전체"
        }
    }

    static var current: AppLockMode {
        AppLockMode(rawValue: UserDefaults.standard.string(forKey: SettingsKey.appLock) ?? "") ?? .off
    }
}

@MainActor
@Observable
final class AppLock {
    static let shared = AppLock()

    /// 설정값(관찰용). 바꿀 때는 `changeMode`로(낮추거나 끌 때 인증).
    private(set) var mode = AppLockMode.current
    /// 앱 전체 잠금 중. 앱을 새로 켤 때도 잠긴 채로 시작한다.
    private(set) var isAppLocked = AppLockMode.current == .whole
    /// 시크릿 탭 잠금이 풀려 있는지(앱을 내리면 다시 잠긴다).
    private(set) var isPrivateUnlocked = false
    private(set) var isAuthenticating = false

    /// 앱이 배경으로 갈 때.
    /// 배경에 다녀왔는지(돌아왔을 때 한 번만 자동으로 인증을 묻는다. Face ID 창이 닫힐 때의 비활성→활성은 제외).
    private(set) var returnedFromBackground = false

    /// 앱이 돌아왔을 때: 배경에 다녀온 경우에만 잠금 화면에서 인증을 한 번 묻는다.
    func appDidBecomeActive() async {
        guard returnedFromBackground else { return }
        returnedFromBackground = false
        if AppLockWindow.isShowing { await unlock() }
    }

    func appDidEnterBackground() {
        returnedFromBackground = true
        switch mode {
        case .off: break
        case .whole: isAppLocked = true
        case .privateOnly: isPrivateUnlocked = false
        }
    }

    /// 지금 잠금 화면을 보여야 하는지. `showingPrivate`: 시크릿 탭(또는 탭 화면의 시크릿 목록)이 보이는 중.
    func needsLock(showingPrivate: Bool) -> Bool {
        // 기기 암호를 꺼서 인증할 수 없으면 잠그지 않는다(잠그면 영영 못 연다, 12/8 리뷰). 암호가 없으면 잠금 의미도 없다.
        guard Self.isAvailable else { return false }
        switch mode {
        case .off: return false
        case .whole: return isAppLocked
        case .privateOnly: return showingPrivate && !isPrivateUnlocked
        }
    }

    func unlock() async {
        guard await authenticate(reason: "Tiptoe 잠금을 풀어요") else { return }
        isAppLocked = false
        isPrivateUnlocked = true
        let actions = afterUnlock
        afterUnlock.removeAll()
        for action in actions { action() }
    }

    /// 앱 전체 잠금 중인지(인증할 수 있는 기기에서).
    var isWholeAppLocked: Bool { mode == .whole && isAppLocked && Self.isAvailable }

    /// 앱 전체가 잠겨 있으면 잠금을 푼 뒤에 한다(다른 앱에서 넘어온 링크·파일: 잠긴 채 뒤에서 열리지 않게, 12/10 보안 리포트 M14).
    func runWhenUnlocked(_ action: @escaping () -> Void) {
        if isWholeAppLocked { afterUnlock.append(action) } else { action() }
    }
    private var afterUnlock: [() -> Void] = []

    /// 잠금 설정 바꾸기. 잠금이 켜져 있으면 어떻게 바꾸든 인증을 먼저 받는다
    /// ("시크릿만 → 앱 전체"로 바꾸며 잠긴 시크릿 탭이 인증 없이 풀리던 것, 12/8 리뷰). 기기 암호가 없으면 인증 없이.
    func changeMode(to newMode: AppLockMode) async {
        guard newMode != mode else { return }
        if mode != .off, Self.isAvailable { guard await authenticate(reason: "앱 잠금 설정을 바꿔요") else { return } }
        mode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: SettingsKey.appLock)
        // 방금 켠 잠금은 이번 사용 중에는 풀린 상태로 둔다(설정 화면이 바로 잠기지 않게).
        isAppLocked = false
        isPrivateUnlocked = true
    }

    private func authenticate(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        context.localizedCancelTitle = "취소"
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// 이 기기에서 잠금을 쓸 수 있는지(기기 암호가 설정돼 있어야 한다).
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// 설정 화면 표시용: Face ID / Touch ID / 기기 암호.
    static var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "기기 암호"
        }
    }
}

/// 잠금 화면을 별도 창으로 맨 위에 띄운다. SwiftUI overlay는 시트·전체 화면(탭 화면·설정) 아래에 깔려
/// 그 위의 시크릿 목록이 그대로 보였다(12/7 리뷰). 키 창이 되므로 하드웨어 키보드 단축키도 뒤로 가지 않는다.
@MainActor
enum AppLockWindow {
    private static var window: UIWindow?
    static var isShowing: Bool { window != nil }
    static func isLockWindow(_ candidate: UIWindow) -> Bool { candidate === window }

    static func update(show: Bool, isPrivateOnly: Bool, onLeavePrivate: @escaping () -> Void) {
        if !show {
            guard let lockWindow = window else { return }
            lockWindow.isHidden = true
            window = nil
            // 앱 창에 키보드·포커스를 돌려준다.
            lockWindow.windowScene?.windows.first { $0 !== lockWindow && !$0.isHidden }?.makeKey()
            return
        }
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState != .unattached }) else { return }
        let lockWindow = UIWindow(windowScene: scene)
        lockWindow.windowLevel = .alert + 1
        // 앱 창의 밝기(다크·라이트·시크릿)를 따른다.
        if let appWindow = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            lockWindow.overrideUserInterfaceStyle = appWindow.overrideUserInterfaceStyle
        }
        let host = UIHostingController(rootView: AppLockView(isPrivateOnly: isPrivateOnly, onLeavePrivate: onLeavePrivate)
            .tint(Color.tiptoeAccent))
        lockWindow.rootViewController = host
        lockWindow.makeKeyAndVisible()
        window = lockWindow
    }
}

/// 잠금 화면. 나타나면 바로 인증을 묻는다.
struct AppLockView: View {
    let isPrivateOnly: Bool
    /// 시크릿 잠금에서 일반 탭으로 나가기.
    let onLeavePrivate: () -> Void
    private let lock = AppLock.shared

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image("TiptoeSymbol")
                .resizable()
                .frame(width: 84, height: 84)
            Text(isPrivateOnly ? "시크릿 탭이 잠겨 있어요" : "Tiptoe가 잠겨 있어요")
                .font(.title3.weight(.semibold))
            Button {
                Task { await lock.unlock() }
            } label: {
                Label("\(AppLock.biometryName)로 열기", systemImage: "lock.open")
                    .frame(minWidth: 200, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .disabled(lock.isAuthenticating)
            if isPrivateOnly {
                Button("일반 탭으로", action: onLeavePrivate)
                    .padding(.top, 4)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task { await lock.unlock() }
    }
}
