import AppIntents
import Foundation

/// 앱 밖(위젯·제어 센터·단축어·Siri)에서 바로 하는 일. 이 파일은 앱과 위젯 확장이 함께 컴파일한다
/// (위젯·제어 센터 버튼이 쓰는 인텐트만). 단축어 전용 인텐트는 앱의 `Tiptoe/Shortcuts/`.
///
/// 인텐트는 앱을 열고(`openAppWhenRun`) 앱 안에서 실행된다: 받은 일을 `QuickActionInbox`에 넣으면
/// 브라우저 화면이 꺼내 처리한다(앱이 막 켜져 화면이 아직 없으면 화면이 뜬 뒤에).
/// 주소·검색어는 앱 안에서만 쓰고 어디로도 보내지 않는다.
enum QuickAction: Equatable, Sendable {
    case newTab
    case privateTab
    case search(String)
    case scanQR
    case open(URL)
}

@MainActor
enum QuickActionInbox {
    static let notification = Notification.Name("TiptoeQuickAction")
    private(set) static var pending: [QuickAction] = []

    static func post(_ action: QuickAction) {
        pending.append(action)
        NotificationCenter.default.post(name: notification, object: nil)
    }

    static func takeAll() -> [QuickAction] {
        defer { pending.removeAll() }
        return pending
    }
}

struct OpenNewTabIntent: AppIntent {
    static let title: LocalizedStringResource = "새 탭 열기"
    static let description = IntentDescription("Tiptoe에서 새 탭을 열고 주소창을 바로 입력할 수 있게 해요.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionInbox.post(.newTab)
        return .result()
    }
}

struct OpenPrivateTabIntent: AppIntent {
    static let title: LocalizedStringResource = "시크릿 탭 열기"
    static let description = IntentDescription("기록·쿠키를 남기지 않는 시크릿 탭을 열어요.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionInbox.post(.privateTab)
        return .result()
    }
}

struct ScanQRIntent: AppIntent {
    static let title: LocalizedStringResource = "QR 코드 스캔"
    static let description = IntentDescription("Tiptoe에서 QR 코드를 읽어요. 기기 안에서만 읽어요.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionInbox.post(.scanQR)
        return .result()
    }
}
