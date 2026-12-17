import Foundation

/// 설정 동기화(iCloud 키-값 저장소). iCloud 동기화를 켰을 때만.
///
/// 기기마다 달라야 하는 값(앱 잠금, 주소창 위치처럼 화면 크기에 따라 다른 것, 마지막 확인 시각 등)은 넘기지 않는다.
/// 충돌은 마지막에 바꾼 쪽이 이긴다(키-값 저장소 동작).
@MainActor
enum SettingsSync {
    /// 동기화하는 설정 키.
    static let keys: [String] = [
        SettingsKey.searchEngine, SettingsKey.customSearchName, SettingsKey.customSearchTemplate,
        SettingsKey.appearance, SettingsKey.tabsLayout,
        SettingsKey.blockAds, SettingsKey.blockTrackers, SettingsKey.hideCookieBanners,
        SettingsKey.stripTrackingParameters, SettingsKey.httpsOnly, SettingsKey.safeBrowsing,
        SettingsKey.backgroundPlayback, SettingsKey.closePrivateTabsOnExit, SettingsKey.autoUpdateRules,
        SettingsKey.newTabBehavior, SettingsKey.homepageKind, SettingsKey.homepageURL,
        SettingsKey.newTabShowsFavorites, SettingsKey.newTabShowsProtection, SettingsKey.newTabShowsRecent,
        SettingsKey.staleTabThreshold,
        "site.protectionOff", "site.javaScriptOff", "site.cookieBannerHidingOff", "site.keptOnErase", "site.pageZoom", "site.darkModeOn",
    ]

    private static var observers: [NSObjectProtocol] = []
    /// 받은 값을 넣는 동안에는 다시 올리지 않는다.
    private static var isApplyingRemote = false
    /// 처음 켠 뒤 클라우드 값이 내려오기를 기다리는 동안에는 올리지 않는다.
    private static var isWaitingForCloud = false

    static func start() {
        guard AppDatabase.isSyncEnabled, observers.isEmpty else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        observers.append(NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main
        ) { note in
            let changed = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { pull(changed) }
        })
        // 같은 스레드에서 바로 받는다(.main 큐로 미루면 pull이 끝난 뒤에 돌아 받은 값을 다시 올렸다, 12/7 재리뷰).
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil
        ) { _ in
            if Thread.isMainThread { MainActor.assumeIsolated { push() } }
        })
        cloud.synchronize()
        // 클라우드 값을 먼저 받는다(있는 키만). 이 기기에만 있는 값은 조금 뒤에 "클라우드에 없는 키만" 올린다:
        // 새 기기에서 클라우드가 아직 안 내려왔을 때 기본값으로 덮어쓰지 않게(12/7 리뷰).
        isWaitingForCloud = true
        pull(nil)
        let before = snapshot()
        Task {
            try? await Task.sleep(for: .seconds(10))
            // 기다리는 동안 사용자가 이 기기에서 바꾼 키만 올린다(받은 값으로 바뀐 키는 제외).
            // 클라우드가 늦게 내려와도 기본값으로 다른 기기 설정을 덮지 않게(12/9 재리뷰).
            let changedHere = keys.filter { !isEqual(before[$0], UserDefaults.standard.object(forKey: $0)) && !pulledKeys.contains($0) }
            isWaitingForCloud = false
            pushMissing()
            let cloud = NSUbiquitousKeyValueStore.default
            for key in changedHere {
                if let value = UserDefaults.standard.object(forKey: key) { cloud.set(value, forKey: key) } else { cloud.removeObject(forKey: key) }
            }
        }
    }

    /// 받은 값으로 바뀐 키(처음 대기 중 사용자 변경과 구분).
    private static var pulledKeys: Set<String> = []

    private static func snapshot() -> [String: Any] {
        var values: [String: Any] = [:]
        for key in keys { if let value = UserDefaults.standard.object(forKey: key) { values[key] = value } }
        return values
    }

    private static func pushMissing() {
        let cloud = NSUbiquitousKeyValueStore.default
        for key in keys where cloud.object(forKey: key) == nil {
            if let local = UserDefaults.standard.object(forKey: key) { cloud.set(local, forKey: key) }
        }
    }

    private static func push() {
        guard !isApplyingRemote, !isWaitingForCloud else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        let defaults = UserDefaults.standard
        for key in keys {
            let local = defaults.object(forKey: key)
            let remote = cloud.object(forKey: key)
            if let local, !isEqual(local, remote) { cloud.set(local, forKey: key) }
            else if local == nil, remote != nil { cloud.removeObject(forKey: key) }
        }
    }

    private static func pull(_ changed: [String]?) {
        let cloud = NSUbiquitousKeyValueStore.default
        let defaults = UserDefaults.standard
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        for key in changed?.filter(keys.contains) ?? keys {
            let remote = cloud.object(forKey: key)
            // 클라우드에 없는 키는 건드리지 않는다(처음 받을 때 로컬 값이 지워지지 않게). 다른 기기에서 지운 키만 지운다.
            if remote == nil && changed == nil { continue }
            // 받은 값 검사: 검색 주소 틀·홈페이지는 이 기기에서 입력할 때와 같은 규칙을 통과해야 쓴다(I11).
            if key == SettingsKey.customSearchTemplate, let text = remote as? String, !text.isEmpty, !SearchEngine.isValidTemplate(text) { continue }
            if key == SettingsKey.homepageURL, let text = remote as? String, !text.isEmpty {
                guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host() != nil else { continue }
            }
            if !isEqual(defaults.object(forKey: key), remote) {
                defaults.set(remote, forKey: key)
                if isWaitingForCloud { pulledKeys.insert(key) }
            }
        }
        SiteSettings.shared.reloadFromDefaults()
        ContentBlocker.shared.reapplyAll()
        BrowserTab.applySafeBrowsingToOpenTabs()
        // 다른 기기에서 차단 목록 자동 갱신을 껐으면 받아 둔 목록도 버린다(설정 화면에서 끌 때와 같게).
        if changed?.contains(SettingsKey.autoUpdateRules) ?? true, !SettingsKey.bool(SettingsKey.autoUpdateRules), RuleUpdater.savedManifest != nil {
            RuleUpdater.removeDownloaded()
            Task { await ContentBlocker.shared.applyCurrentSources() }
        }
    }

    private static func isEqual(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a as NSObject, b as NSObject): a.isEqual(b)
        default: false
        }
    }
}
