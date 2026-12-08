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
    func appDidEnterBackground() {
        switch mode {
        case .off: break
        case .whole: isAppLocked = true
        case .privateOnly: isPrivateUnlocked = false
        }
    }

    /// 지금 잠금 화면을 보여야 하는지. `showingPrivate`: 시크릿 탭(또는 탭 화면의 시크릿 목록)이 보이는 중.
    func needsLock(showingPrivate: Bool) -> Bool {
        switch mode {
        case .off: false
        case .whole: isAppLocked
        case .privateOnly: showingPrivate && !isPrivateUnlocked
        }
    }

    func unlock() async {
        guard await authenticate(reason: "Tiptoe 잠금을 풀어요") else { return }
        isAppLocked = false
        isPrivateUnlocked = true
    }

    /// 잠금 설정 바꾸기. 지금보다 약하게(끄기·앱 전체 → 시크릿만) 바꿀 때는 인증을 먼저 받는다.
    func changeMode(to newMode: AppLockMode) async {
        guard newMode != mode else { return }
        let weaker = mode == .whole || (mode == .privateOnly && newMode == .off)
        if weaker { guard await authenticate(reason: "앱 잠금 설정을 바꿔요") else { return } }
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
