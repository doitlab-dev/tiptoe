import AppIntents

/// 단축어 앱·Siri·Spotlight에 바로 보이는 Tiptoe 동작. 인텐트 본체는 `Shared/QuickActions.swift`(위젯과 함께 씀).
struct TiptoeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenNewTabIntent(),
                    phrases: ["\(.applicationName)에서 새 탭 열기", "\(.applicationName) 새 탭", "Open a new tab in \(.applicationName)"],
                    shortTitle: "새 탭", systemImageName: "plus.square")
        AppShortcut(intent: OpenPrivateTabIntent(),
                    phrases: ["\(.applicationName)에서 시크릿 탭 열기", "\(.applicationName) 시크릿 탭", "Open a private tab in \(.applicationName)"],
                    shortTitle: "시크릿 탭", systemImageName: "eye.slash")
        AppShortcut(intent: SearchInTiptoeIntent(),
                    phrases: ["\(.applicationName)에서 검색", "Search in \(.applicationName)"],
                    shortTitle: "검색", systemImageName: "magnifyingglass")
        AppShortcut(intent: ScanQRIntent(),
                    phrases: ["\(.applicationName)로 QR 스캔", "Scan a QR code with \(.applicationName)"],
                    shortTitle: "QR 스캔", systemImageName: "qrcode.viewfinder")
        AppShortcut(intent: CleanLinkIntent(),
                    phrases: ["\(.applicationName)로 링크 정리", "Clean a link with \(.applicationName)"],
                    shortTitle: "깨끗한 링크로", systemImageName: "link")
    }
}
