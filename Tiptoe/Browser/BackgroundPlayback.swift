import UIKit
import WebKit

/// 백그라운드 재생: 앱이 내려가면 WebKit이 페이지 영상을 멈추므로,
/// 내려가기 직전에 재생 중이던 미디어를 표시해 두었다가 내려간 뒤 다시 재생한다.
/// (Info.plist audio 백그라운드 모드 + 오디오 세션 playback이 있어야 소리가 이어진다.)
@MainActor
final class BackgroundPlayback {
    static let shared = BackgroundPlayback()
    static let world = WKContentWorld.world(name: "TiptoeMedia")

    private weak var store: TabStore?
    private var observers: [NSObjectProtocol] = []

    private static let markScript = """
    let count = 0;
    for (const m of document.querySelectorAll('video, audio')) {
      // 소리 나는, 실제로 보던 영상만 (피드의 음소거 미리보기 등은 제외)
      const audible = !m.muted && m.volume > 0;
      if (!m.paused && !m.ended && audible && m.currentTime > 1) { m.dataset.tiptoeResume = '1'; count++; } else { delete m.dataset.tiptoeResume; }
    }
    return count;
    """

    /// 표시는 지우지 않는다: 첫 시도 직후 WebKit이 다시 멈춰도 다음 시도에서 다시 튼다.
    /// (표시는 다음에 앱을 내릴 때 markScript가 새로 정한다.)
    /// 돌려주는 값: 표시한 미디어 중 아직 멈춰 있어 다시 틀기를 시도한 수(0이면 모두 재생 중).
    private static let resumeScript = """
    let count = 0;
    for (const m of document.querySelectorAll('[data-tiptoe-resume]')) {
      if (m.paused && m.isConnected && !m.ended) { m.play().catch(() => {}); count++; }
    }
    return count;
    """

    private var resumeTask: Task<Void, Never>?

    /// 페이지의 영상을 PiP(작은 화면)로 띄운다. 사이트가 PiP 버튼을 숨겨 둔 경우(유튜브 등)에도 동작.
    /// - Parameter onlyPlaying: true면 재생 중인 영상이 있을 때만.
    /// - Returns: "ok" / "none"(영상 없음) / "unsupported"
    private static let pipScript = """
    // 주소창 PiP 버튼(MediaWatcher)과 같은 기준을 먼저 본다: 재생 중 · 소리 남 · 어느 정도 큰 영상.
    const all = Array.from(document.querySelectorAll('video')).filter((v) => v.readyState > 0);
    const main = (v) => !v.paused && !v.ended && !v.muted && v.volume > 0 && v.clientWidth >= 160;
    const area = (v) => v.clientWidth * v.clientHeight;
    let videos = all.filter(main);
    if (!videos.length && !onlyPlaying) { videos = all; }
    if (!videos.length) { return 'none'; }
    videos.sort((a, b) => ((b.paused ? 0 : 1) - (a.paused ? 0 : 1)) || (area(b) - area(a)));
    const v = videos[0];
    v.disablePictureInPicture = false;
    v.removeAttribute('disablepictureinpicture');
    if (v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture')) {
      v.webkitSetPresentationMode('picture-in-picture');
      // 실제로 바뀌었는지 확인한다 (페이지나 iOS가 거절할 수 있음).
      for (let i = 0; i < 10 && v.webkitPresentationMode !== 'picture-in-picture'; i++) {
        await new Promise((r) => setTimeout(r, 100));
      }
      return v.webkitPresentationMode === 'picture-in-picture' ? 'ok' : 'failed';
    }
    if (document.pictureInPictureEnabled) {
      try { await v.requestPictureInPicture(); return 'ok'; } catch (e) { return 'failed'; }
    }
    return 'unsupported';
    """

    @discardableResult
    func enterPictureInPicture(_ tab: BrowserTab, onlyPlaying: Bool = false) async -> String {
        let result = try? await tab.webView.callAsyncJavaScript(Self.pipScript, arguments: ["onlyPlaying": onlyPlaying], contentWorld: Self.world)
        #if DEBUG
        NSLog("[PiP] %@ → %@", tab.url?.host() ?? "-", String(describing: result))
        #endif
        return result as? String ?? "unsupported"
    }

    func start(store: TabStore) {
        self.store = store
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BackgroundPlayback.shared.willResignActive() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BackgroundPlayback.shared.didEnterBackground() }
        })
        // 앱으로 돌아오면 남은 다시 틀기는 취소 (사용자가 직접 멈춘 걸 다시 틀지 않게).
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BackgroundPlayback.shared.resumeTask?.cancel() }
        })
    }

    private var isEnabled: Bool { SettingsKey.bool(SettingsKey.backgroundPlayback) }

    private func willResignActive() {
        guard isEnabled, let store else { return }
        // 지금 보고 있는 탭만 (뒤에 깔린 탭의 영상까지 다시 틀지 않도록).
        guard let tab = store.selectedTab, tab.url != nil, tab.hasWebView else { return }
        markTask = Task {
            let marked = try? await tab.webView.callAsyncJavaScript(Self.markScript, contentWorld: Self.world)
            #if DEBUG
            NSLog("[BackgroundPlayback] marked: %@", String(describing: marked))
            #endif
            return (marked as? Int) ?? 0
        }
    }

    /// 앱을 내리기 직전에 표시한 "소리 나며 재생 중이던" 미디어 수.
    private var markTask: Task<Int, Never>?

    private func didEnterBackground() {
        guard isEnabled else { return }
        // 표시(willResignActive) 결과를 기다리지 않는다: 같은 페이지로 가는 스크립트는 순서대로 실행되므로
        // 다시 틀기 스크립트는 항상 표시 뒤에 돈다. (예전엔 표시 결과가 늦게 와서 아무것도 다시 틀지 않는 경우가 있었다.)
        // 시크릿 탭은 배경에서 다시 틀지 않는다(주변에 들리지 않게, 12/10 보안 리포트 M8).
        guard let tab = store?.selectedTab, tab.url != nil, tab.hasWebView, !tab.isShutDown, !tab.isPrivate else { return }
        resumeTask?.cancel()
        // 백그라운드 실행 시간: 시간이 다 되면(만료) 남은 작업을 멈추고 정확히 한 번 반납한다.
        let token = BackgroundTaskToken()
        token.id = UIApplication.shared.beginBackgroundTask(withName: "resume-media") {
            MainActor.assumeIsolated {
                BackgroundPlayback.shared.resumeTask?.cancel()
                token.end()
            }
        }
        let marking = markTask
        markTask = nil
        resumeTask = Task { [weak tab] in
            defer { token.end() }
            // 실제로 재생 중이던 미디어가 없으면 백그라운드 작업을 바로 끝낸다(필요할 때만 백그라운드 실행).
            guard let marking, await marking.value > 0 else { return }
            // WebKit이 멈춘 직후에 다시 재생. 세 번(1.5초까지)만 시도하던 때는 가끔 다시 틀지 못하고 꺼진 채로 남았다
            // (12/15 사용자 보고: 백그라운드 재생이 간헐적으로 풀림). 8초 동안 확인하며, 두 번 연속 모두 재생 중이면 끝낸다.
            var playingChecks = 0
            for delay in [80, 250, 500, 800, 1200, 1500, 2000, 2000] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let tab, !tab.isShutDown else { return }
                let stillPaused = (try? await tab.webView.callAsyncJavaScript(Self.resumeScript, contentWorld: Self.world)) as? Int ?? 0
                playingChecks = stillPaused == 0 ? playingChecks + 1 : 0
                if playingChecks >= 2 { break }
            }
            #if DEBUG
            if let tab {
                let state = await tab.webView.requestMediaPlaybackState()
                NSLog("[BackgroundPlayback] %@ state after resume: %d", tab.url?.host() ?? "-", state.rawValue)
            }
            #endif
        }
    }
}

/// beginBackgroundTask 식별자를 정확히 한 번만 반납하기 위한 상자.
@MainActor
private final class BackgroundTaskToken {
    var id: UIBackgroundTaskIdentifier = .invalid
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// 페이지에서 영상이 재생 중인지 지켜본다 (주소창 PiP 버튼 표시용).
/// 소리가 나고 화면에 어느 정도 크기로 보이는 영상만 센다 (피드의 음소거 미리보기 제외).
@MainActor
final class MediaWatcher: NSObject, WKScriptMessageHandler {
    static let shared = MediaWatcher()
    static let handlerName = "tiptoeMedia"

    private let tabs = NSMapTable<WKWebView, BrowserTab>.weakToWeakObjects()

    private static let script = WKUserScript(source: """
    (() => {
      let last = null;
      const check = () => {
        const playing = Array.from(document.querySelectorAll('video')).some((v) =>
          !v.paused && !v.ended && v.readyState > 1 && !v.muted && v.volume > 0 && v.clientWidth >= 160);
        if (playing !== last) {
          last = playing;
          window.webkit.messageHandlers.\(handlerName).postMessage(playing);
        }
      };
      for (const type of ['play', 'playing', 'pause', 'ended', 'emptied', 'volumechange']) {
        document.addEventListener(type, () => setTimeout(check, 0), true);
      }
      // 영상이 재생 중에 페이지에서 통째로 빠지면(SPA 이동) 이벤트가 오지 않으므로, 재생 중일 때만 가끔 다시 확인한다.
      setInterval(() => { if (last) { check(); } }, 3000);

      // iPhone 영상 전체 화면을 쓸어내려 닫으면 WebKit이 영상을 멈춘다(Safari는 계속 재생, 12/14 사용자 보고 iPhone 13).
      // 전체 화면이 끝날 때 재생 중이었으면(끝나기 직전 0.6초 안에 멈춘 것 포함) 다시 튼다.
      // 전체 화면에서 사용자가 멈추고 한참 뒤에 닫은 경우는 그대로 둔다.
      // 전체 화면마다 한 번만 다시 튼다: 다시 재생되면(또는 1.6초가 지나면) 끝내고, 그 뒤의 멈춤은 사용자 뜻으로 둔다(1.0.5 리뷰).
      let session = null;
      const finish = (s) => { if (session === s) { session = null; } };
      const resume = (s) => {
        if (s.resumed) { return; }
        s.resumed = true;
        for (const delay of [80, 400, 1000]) {
          setTimeout(() => {
            const v = s.video;
            // 앱을 내리는 중(화면 잠금 등)·PiP로 바뀐 경우는 다시 틀지 않는다(시크릿 탭 멈춤과 충돌 방지).
            if (session === s && v.paused && !v.ended && v.isConnected && !document.hidden
                && v.webkitPresentationMode !== 'picture-in-picture') { v.play().catch(() => {}); }
          }, delay);
        }
      };
      document.addEventListener('webkitbeginfullscreen', (e) => {
        session = { video: e.target, pausedAt: 0, endedAt: 0, playingAtEnd: false, resumed: false };
      }, true);
      document.addEventListener('pause', (e) => {
        const s = session;
        if (!s || e.target !== s.video) { return; }
        if (s.endedAt) {
          // 닫히는 과정에서 WebKit이 멈춘 것(끝난 직후). 다시 튼 뒤의 멈춤은 사용자가 한 것으로 보고 끝낸다.
          if (s.resumed) { finish(s); } else if (s.playingAtEnd && Date.now() - s.endedAt < 1500) { resume(s); }
          return;
        }
        s.pausedAt = Date.now();
      }, true);
      document.addEventListener('playing', (e) => {
        const s = session;
        if (!s || e.target !== s.video) { return; }
        // 다시 튼 뒤 재생되면 끝. 닫힐 때 아직 재생 중이라 WebKit의 멈춤을 기다리는 중이면 세션을 남겨 둔다(오늘 리뷰).
        if (s.endedAt) { if (s.resumed) { finish(s); } } else { s.pausedAt = 0; }
      }, true);
      document.addEventListener('webkitendfullscreen', (e) => {
        const s = session;
        if (!s || e.target !== s.video) { return; }
        const v = s.video;
        s.endedAt = Date.now();
        s.playingAtEnd = !v.ended && (!v.paused || (s.pausedAt > 0 && s.endedAt - s.pausedAt < 600));
        if (s.playingAtEnd && v.paused) { resume(s); }
        setTimeout(() => finish(s), 1600);
      }, true);
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: BackgroundPlayback.world)

    static func install(in controller: WKUserContentController) {
        controller.addUserScript(script)
        controller.add(shared, contentWorld: BackgroundPlayback.world, name: handlerName)
    }

    func register(_ webView: WKWebView, tab: BrowserTab) {
        tabs.setObject(tab, forKey: webView)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = tabs.object(forKey: webView),
              let playing = message.body as? Bool else { return }
        tab.hasPlayingVideo = playing
    }
}
