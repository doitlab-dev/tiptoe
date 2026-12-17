import AVFoundation
import SwiftData
import SwiftUI

@main
struct TiptoeApp: App {
    /// 탭 저장소는 **창이 뜬 뒤에** 만든다.
    /// 창이 생기기 전에 WKWebView를 만들면 그 웹뷰의 제스처가 UIKit에 등록되지 않아,
    /// 첫 터치에서 `-[UIGestureRecognizer _delayTouchesForEvent:inPhase:]` 크래시가 난다
    /// (TestFlight 1.0(1)~(3), iOS 27 실기기).
    @State private var store: TabStore?
    @State private var library: LibraryStore
    /// 저장소가 만들어지기 전에 들어온 외부 링크.
    @State private var pendingURLs: [URL] = []
    @Environment(\.scenePhase) private var scenePhase

    private let container: ModelContainer?

    init() {
        // 웹페이지 소리를 미디어 재생으로 취급: 무음 스위치와 상관없이 나오고, 앱을 내려도 이어진다.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        DownloadDiagnostics.removeLeftovers()
        DownloadManager.removePrivatePDFLeftovers()
        // 차단 목록 준비는 창을 기다리지 않고 바로 시작한다(웹뷰가 아니라 규칙 저장소만 쓰므로 창 전에 해도 안전).
        // 처음 설치 때 컴파일(광고 목록 약 3초)이 창이 뜬 뒤에야 시작돼 차단이 늦게 붙었다(12/3 사용자).
        Task { @MainActor in await ContentBlocker.shared.prepare() }
        #if DEBUG
        // -screen 데모 실행은 실제 저장 탭을 건드리지 않게 메모리에만.
        let inMemory = DebugLaunch.usesMemoryStore
        #else
        let inMemory = false
        #endif
        let container = AppDatabase.makeContainer(inMemory: inMemory)
        self.container = container
        let library = LibraryStore(container: container)
        LibraryStore.shared = library
        _library = State(initialValue: library)
    }

    /// 다른 앱에서 넘어온 링크·파일 열기.
    private func openIncoming(_ url: URL) {
        // 파일 앱·공유 시트에서 "Tiptoe로 열기"로 넘어온 PDF·HTML.
        if url.isFileURL {
            guard let file = OpenedFiles.importFile(url) else { return }
            if let store { store.newTab(url: file) } else { pendingURLs.append(file) }
            return
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        // 기본 브라우저 요건: 받은 주소 그대로 연다.
        if let store {
            store.newTab(url: url, exact: true)
        } else {
            pendingURLs.append(url)
        }
    }

    private static var hasKeyWindow: Bool {
        UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.keyWindow != nil }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let store {
                    BrowserView(store: store)
                } else {
                    Color(.systemGroupedBackground).ignoresSafeArea()
                }
            }
            .environment(library)
            .tint(.tiptoeAccent)
            .task {
                guard store == nil else { return }
                // 웹뷰는 창이 생긴 뒤에 만들어야 한다(창 전에 만들면 첫 터치 크래시, CLAUDE.md).
                // .task가 창보다 먼저 도는 기기를 대비해 키 윈도우가 생길 때까지 잠깐 기다린다.
                for _ in 0..<60 where !Self.hasKeyWindow {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard store == nil else { return }
                let created = TabStore(persistence: container.map(TabPersistence.init))
                let opened = pendingURLs
                for url in opened { created.newTab(url: url, exact: true) }
                pendingURLs.removeAll()
                // 방금 연 탭은 주소가 아직 비어 있을 수 있으니(웹뷰가 불러오는 중) 넘겨받은 파일도 남긴다.
                OpenedFiles.removeUnused(keeping: created.tabs.compactMap(\.url) + opened)
                TabSnapshots.removeUnused(keeping: Set(created.tabs.filter { !$0.isPrivate }.map(\.id)))
                store = created
                // 어느 그룹도 쓰지 않는 로그인 격리 저장소 정리(그룹을 닫은 뒤 남은 것 등).
                // 앱을 켜자마자 부르면 WebKit이 준비되기 전이라 저장소 목록 조회가 크래시한다(12/17 시뮬레이터): 첫 화면이 뜬 뒤에.
                Task {
                    try? await Task.sleep(for: .seconds(8))
                    await created.removeUnusedIsolatedStores()
                }
                DownloadManager.shared.store = created
                BackgroundPlayback.shared.start(store: created)
                SettingsSync.start()
            }
            // 기본 브라우저일 때 다른 앱에서 넘어온 링크는 새 탭으로 연다.
            .onOpenURL { url in
                // 앱 전체가 잠겨 있으면 잠금을 푼 뒤에 연다(뒤에서 페이지가 열리거나 파일이 복사되지 않게).
                AppLock.shared.runWhenUnlocked { openIncoming(url) }
            }
        }
        .onChange(of: scenePhase) { oldPhase, phase in
            if phase == .active {
                PrivacyCover.hide()
                // 잠금 화면이 배경에서 떠 있었으면 그때 시도한 인증은 실패했으므로, 돌아왔을 때 다시 묻는다.
                Task { await AppLock.shared.appDidBecomeActive() }
                DefaultBrowserStatus.shared.refreshIfNeeded()
                // 차단 목록 원격 갱신: 하루 한 번까지(설정에서 끌 수 있음).
                Task { await ContentBlocker.shared.checkForUpdates() }
            } else {
                // 시크릿 탭(또는 탭 화면의 시크릿 목록)을 보고 있었다면 앱 전환 화면에 내용이 남지 않게 가린다.
                // 앱 전체 잠금이면 늘 가린다.
                // 잠금 화면이 이미 떠 있으면(Face ID 확인 중 등) 가림막을 덮지 않는다.
                if !AppLockWindow.isShowing, !AppLock.shared.isAuthenticating,
                   store?.isShowingPrivateContent == true || store?.selectedTab?.isPrivate == true || AppLock.shared.mode == .whole {
                    PrivacyCover.show()
                }
                if phase == .background {
                    AppLock.shared.appDidEnterBackground()
                    // 시크릿 탭을 보다 내리면 소리를 멈추고(주변에 들리지 않게), 시크릿 탭 미리보기 그림은 메모리에서도 버린다(M8·L7).
                    if let selected = store?.selectedTab, selected.isPrivate, selected.hasWebView { selected.webView.pauseAllMediaPlayback() }
                    for tab in store?.tabs ?? [] where tab.isPrivate { tab.forgetSnapshot() }
                }
                // 다시 켰을 때 탭 화면에 최신 화면이 보이게 지금 탭을 찍어 둔다.
                if let tab = store?.selectedTab, oldPhase == .active, phase == .inactive { Task { await tab.captureSnapshot() } }
                store?.saveNow(full: true)
                ProtectionStats.shared.flushNow()
            }
        }
    }
}
