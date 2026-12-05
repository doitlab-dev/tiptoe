import Observation
import UIKit

/// Tiptoe가 기본 브라우저인지. iOS가 호출 횟수를 강하게 제한하므로 결과를 저장해 두고
/// 하루 한 번(또는 설정 앱에 다녀온 직후 한 번)만 다시 묻는다.
@MainActor
@Observable
final class DefaultBrowserStatus {
    static let shared = DefaultBrowserStatus()

    /// nil = 아직 모름 (권한이 없거나 확인 실패). 이때는 안내 카드를 보여 준다.
    private(set) var isDefault: Bool?

    private enum Keys {
        static let value = "defaultBrowser.isDefault"
        static let checkedAt = "defaultBrowser.checkedAt"
    }

    /// 설정 앱으로 보냈는지 (돌아오면 바로 다시 확인).
    @ObservationIgnored private var awaitingReturn = false

    private init() {
        isDefault = UserDefaults.standard.object(forKey: Keys.value) as? Bool
    }

    /// 앱이 활성화될 때 호출.
    func refreshIfNeeded() {
        let last = UserDefaults.standard.object(forKey: Keys.checkedAt) as? Date
        let stale = last.map { Date().timeIntervalSince($0) > 86_400 } ?? true
        guard stale || awaitingReturn else { return }
        awaitingReturn = false
        check()
    }

    /// iOS 설정의 "기본 앱" 화면을 바로 연다(설정 > 앱 > 기본 앱 → 브라우저 앱).
    /// 예전에는 Tiptoe 항목을 열어 권한 목록 맨 아래의 "기본 브라우저 앱"을 찾아야 했다(12/3 사용자: 너무 안쪽).
    func openSystemSettings() {
        awaitingReturn = true
        let appSettings = URL(string: UIApplication.openSettingsURLString)
        guard let url = URL(string: UIApplication.openDefaultApplicationsSettingsURLString) else {
            if let appSettings { UIApplication.shared.open(appSettings) }
            return
        }
        // 열지 못하면(시뮬레이터 등) 예전처럼 Tiptoe 항목을 연다.
        UIApplication.shared.open(url) { opened in
            if !opened, let appSettings { UIApplication.shared.open(appSettings) }
        }
    }

    private func check() {
        do {
            let value = try UIApplication.shared.isDefault(.webBrowser)
            isDefault = value
            UserDefaults.standard.set(value, forKey: Keys.value)
            UserDefaults.standard.set(Date(), forKey: Keys.checkedAt)
        } catch {
            // 호출 제한·권한 없음: 이전 값을 그대로 둔다.
            #if DEBUG
            NSLog("[DefaultBrowser] status unavailable: %@", String(describing: error))
            #endif
        }
    }
}
