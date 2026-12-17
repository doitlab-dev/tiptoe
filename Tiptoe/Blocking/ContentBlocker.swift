import Foundation
import Observation
import WebKit

/// 번들에 넣은 필터 목록(EasyList 등)을 WKContentRuleList로 컴파일해 모든 탭에 적용한다.
/// 컴파일 결과는 WebKit이 디스크에 캐시하므로 두 번째 실행부터는 바로 불러온다.
@MainActor
@Observable
final class ContentBlocker {
    static let shared = ContentBlocker()

    enum Kind: String, CaseIterable, Identifiable {
        case ads, privacy, cookies
        var id: String { rawValue }

        var label: String {
            switch self {
            case .ads: "광고"
            case .privacy: "추적기"
            case .cookies: "쿠키 동의 배너"
            }
        }

        var settingKey: String {
            switch self {
            case .ads: SettingsKey.blockAds
            case .privacy: SettingsKey.blockTrackers
            case .cookies: SettingsKey.hideCookieBanners
            }
        }

        var isEnabled: Bool { SettingsKey.bool(settingKey) }
    }

    struct ListInfo: Decodable {
        let version: String
        let rules: Int
        /// 변환한 규칙 JSON의 내용 해시 (convert.py가 기록).
        let hash: String?
    }

    private(set) var isReady = false
    /// 광고 목록이 붙었는지. 처음 설치·목록 갱신 뒤엔 컴파일에 수십 초가 걸려서, 눈에 보이는 광고 목록을 먼저 만든다.
    private(set) var isAdsReady = false
    /// 차단 준비 중(광고 목록이 아직 없음)인지: 주소창 표시용.
    var isPreparing: Bool { !isAdsReady && failure == nil && !isFinishedObservable }
    private var isFinishedObservable = false
    /// 준비 과정이 (성공이든 실패든) 끝났는지.
    @ObservationIgnored private var isFinished = false
    private(set) var failure: String?
    private(set) var info: [String: ListInfo] = [:]

    @ObservationIgnored private var lists: [Kind: WKContentRuleList] = [:]
    /// 사용자가 직접 숨긴 요소 규칙 (HiddenElements). 사이트 보호를 꺼도 적용한다.
    @ObservationIgnored private var userList: WKContentRuleList?
    @ObservationIgnored private var userListVersion = 0
    private static let userListIdentifier = "tiptoe-user.hidden-elements"
    /// 막은 수를 셀 때 쓰는 차단 도메인 목록.
    @ObservationIgnored private(set) var blockedHosts: Set<String> = []
    /// 규칙을 붙인 웹뷰 컨트롤러들과, 마지막으로 적용한 조합.
    @ObservationIgnored private let controllers = NSHashTable<WKUserContentController>.weakObjects()
    /// 컨트롤러별 상태. 컨트롤러가 해제되면 함께 사라진다(ObjectIdentifier는 주소 재사용으로 새 탭과 섞일 수 있어 쓰지 않음).
    @ObservationIgnored private let appliedStates = NSMapTable<WKUserContentController, AppliedState>.weakToStrongObjects()

    private final class AppliedState {
        var key: String?
        var host: String?
        var isPrivate = false
        /// 이번만 보호 끄기(탭 단위, `BrowserTab.protectionPausedSite`).
        var protectionPaused = false
    }

    private func state(for controller: WKUserContentController) -> AppliedState {
        if let existing = appliedStates.object(forKey: controller) { return existing }
        let created = AppliedState()
        appliedStates.setObject(created, forKey: controller)
        return created
    }
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    private init() {}

    // MARK: - 준비

    func prepare() async {
        if let prepareTask { return await prepareTask.value }
        let task = Task { await load() }
        prepareTask = task
        await task.value
    }

    private func load() async {
        // 준비에 실패해도(목록 파일 없음 등) 이동이 매번 2초씩 기다리지 않게 "끝남"은 반드시 표시한다.
        defer { isFinished = true; isFinishedObservable = true }
        #if DEBUG
        NSLog("[ContentBlocker] load start")
        #endif
        guard let metaURL = Bundle.main.url(forResource: "metadata", withExtension: "json"),
              let metaData = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode([String: ListInfo].self, from: metaData) else {
            failure = "필터 목록 정보를 읽지 못했어요"
            return
        }
        info = meta

        guard let store = WKContentRuleListStore.default() else {
            failure = "콘텐츠 차단 저장소를 열 수 없어요"
            return
        }


        // 2) 목록 세 개를 동시에 불러온다/컴파일한다. 하나 준비될 때마다 바로 모든 탭에 붙인다.
        // 캐시 이름은 목록 버전 + 파일 크기로 정한다. 앱 빌드 번호를 넣으면 업데이트마다 17MB를 다시 컴파일해 20~30초 걸린다.
        let jobs = Self.jobs(bundled: meta)
        let wanted = Set(jobs.map(\.1))
        for (kind, _, _) in jobs { if let used = usedInfo[kind] { info[kind.rawValue] = used } }
        // 1) 캐시에 있는 목록은 바로 붙이고, 없는 것만 컴파일한다. WebKit은 컴파일을 하나씩 처리하므로
        // 동시에 맡기면 광고 목록이 맨 뒤로 밀릴 수 있다: 광고 → 추적기 → 쿠키 배너 순서로 하나씩.
        var missing: [(Kind, String, URL?)] = []
        for (kind, identifier, url) in jobs {
            if let cached = try? await store.contentRuleList(forIdentifier: identifier) {
                attach(cached, kind: kind)
            } else {
                missing.append((kind, identifier, url))
            }
        }
        // 처음 설치·목록 갱신 때: 광고 목록을 가장 먼저 컴파일한다. 직접 숨긴 요소 규칙(작음)은 그 뒤에
        // (규칙 저장소의 첫 작업이 0.6초쯤 걸려 광고 차단이 그만큼 늦게 붙었다, 12/3 측정).
        if let ads = missing.first(where: { $0.0 == .ads }) {
            await loadList(ads.0, identifier: ads.1, url: ads.2, store: store)
        }
        await rebuildUserRules(reapply: false)
        applyToAll()
        // 여기서 "광고 준비"를 켠다: 캐시에 있던 목록(보통 셋 다)과 직접 숨긴 요소까지 붙은 뒤라
        // 첫 페이지가 추적기·쿠키 배너 차단 없이 열리지 않는다(12/3 리뷰). 광고 목록이 실패해도 켠다(이동마다 기다리지 않게).
        isAdsReady = true
        for (kind, identifier, url) in missing where kind != .ads {
            await loadList(kind, identifier: identifier, url: url, store: store)
        }

        // 예전 버전 규칙은 지운다.
        if let identifiers = await store.availableIdentifiers() {
            for old in identifiers where old.hasPrefix("tiptoe.") && !wanted.contains(old) {
                try? await store.removeContentRuleList(forIdentifier: old)
            }
        }

        let hostsURL = RuleUpdater.downloadedBlockedHosts() ?? Bundle.main.url(forResource: "blocked-hosts", withExtension: "txt")
        blockedHosts = await Task.detached(priority: .utility) {
            guard let url = hostsURL,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return Set<String>() }
            return Set(text.split(separator: "\n").map(String.init))
        }.value

        isReady = true
        #if DEBUG
        NSLog("[ContentBlocker] ready: %@ hosts: %d failure: %@", lists.keys.map(\.rawValue).sorted().joined(separator: ","), blockedHosts.count, failure ?? "none")
        #endif
        applyToAll()
    }

    /// 목록마다 쓸 파일과 캐시 이름. 원격으로 받은 목록이 앱에 든 것보다 새로우면 그걸 쓴다(`RuleUpdater`).
    /// 캐시 이름은 내용 해시로 정한다(앱 빌드 번호를 넣으면 업데이트마다 17MB를 다시 컴파일해 20~30초 걸린다).
    @ObservationIgnored private var usedInfo: [Kind: ListInfo] = [:]

    private static func jobs(bundled meta: [String: ListInfo]) -> [(Kind, String, URL?)] {
        Kind.allCases.map { kind in
            if let downloaded = RuleUpdater.downloadedList(kind.rawValue, newerThan: meta[kind.rawValue]) {
                shared.usedInfo[kind] = ListInfo(version: downloaded.info.version, rules: downloaded.info.rules, hash: downloaded.info.hash)
                return (kind, "tiptoe.\(kind.rawValue).\(downloaded.info.hash)", downloaded.url)
            }
            shared.usedInfo[kind] = meta[kind.rawValue]
            let url = Bundle.main.url(forResource: kind.rawValue, withExtension: "json")
            let size = url.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
            let identifier = meta[kind.rawValue]?.hash.map { "tiptoe.\(kind.rawValue).\($0)" }
                ?? "tiptoe.\(kind.rawValue).\(meta[kind.rawValue]?.version ?? "0").\(size)"
            return (kind, identifier, url)
        }
    }

    /// 원격 갱신을 확인하고, 바뀐 목록이 있으면 컴파일해 열린 탭에 붙인다(다음 페이지 이동부터).
    func checkForUpdates(force: Bool = false) async {
        await prepare()  // 앱을 막 켰을 때: 앱에 든 목록 준비가 끝난 뒤에 확인한다.
        guard await RuleUpdater.checkIfNeeded(force: force) else { return }
        await applyCurrentSources()
    }

    /// 설정을 바꿨을 때 등: 지금 쓸 목록(받은 것/앱 것)으로 다시 맞춘다.
    /// 앞의 맞추기가 끝난 뒤에 차례로 한다(자동 갱신 스위치를 빠르게 껐다 켜면 겹쳐 돌며 쓰던 규칙을 지울 수 있었다, 12/8 리뷰).
    @ObservationIgnored private var sourcesTask: Task<Void, Never>?

    func applyCurrentSources() async {
        let previous = sourcesTask
        let task = Task { @MainActor in
            await previous?.value
            await self.prepare()
            await self.applyCurrentSourcesNow()
        }
        sourcesTask = task
        await task.value
    }

    private func applyCurrentSourcesNow() async {
        guard let metaURL = Bundle.main.url(forResource: "metadata", withExtension: "json"),
              let metaData = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode([String: ListInfo].self, from: metaData),
              let store = WKContentRuleListStore.default() else { return }
        let jobs = Self.jobs(bundled: meta)
        for (kind, identifier, url) in jobs {
            if let used = usedInfo[kind] { info[kind.rawValue] = used }
            guard lists[kind]?.identifier != identifier else { continue }
            if let cached = try? await store.contentRuleList(forIdentifier: identifier) {
                attach(cached, kind: kind)
            } else {
                await loadList(kind, identifier: identifier, url: url, store: store)
            }
        }
        let hostsURL = RuleUpdater.downloadedBlockedHosts() ?? Bundle.main.url(forResource: "blocked-hosts", withExtension: "txt")
        blockedHosts = await Task.detached(priority: .utility) {
            guard let url = hostsURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return Set<String>() }
            return Set(text.split(separator: "\n").map(String.init))
        }.value
        applyToAll()
        let wanted = Set(jobs.map(\.1))
        if let identifiers = await store.availableIdentifiers() {
            for old in identifiers where old.hasPrefix("tiptoe.") && !wanted.contains(old) {
                try? await store.removeContentRuleList(forIdentifier: old)
            }
        }
    }

    /// 목록 하나를 캐시에서 꺼내거나 컴파일하고, 준비되면 바로 모든 탭에 붙인다.
    private func loadList(_ kind: Kind, identifier: String, url: URL?, store: WKContentRuleListStore) async {
        guard let url else { failure = "\(kind.label) 목록 파일이 없어요"; return }
        let json = await Task.detached(priority: .userInitiated) { try? String(contentsOf: url, encoding: .utf8) }.value
        guard let json else { failure = "\(kind.label) 목록 파일을 읽지 못했어요"; return }

        do {
            let start = ContinuousClock.now
            let list = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
            #if DEBUG
            NSLog("[ContentBlocker] compiled %@ in %@", kind.rawValue, String(describing: ContinuousClock.now - start))
            #endif
            attach(list, kind: kind)
            // 이 목록의 예전 오류는 지운다(복구돼도 오류 표시가 남던 것).
            if failure?.hasPrefix(kind.label) == true { failure = nil }
        } catch {
            failure = "\(kind.label) 목록 컴파일 실패: \(error.localizedDescription)"
        }
    }

    private func attach(_ list: WKContentRuleList?, kind: Kind) {
        lists[kind] = list
        // 캐시에서 붙여 복구된 경우에도 이 목록의 예전 오류 표시를 지운다.
        if list != nil, failure?.hasPrefix(kind.label) == true { failure = nil }
        applyToAll()
    }

    /// 준비된 목록을 모든 탭에 다시 붙인다 (페이지별 사이트 설정은 다음 이동 때 다시 맞춘다).
    private func applyToAll() {
        for controller in controllers.allObjects {
            let state = state(for: controller)
            state.key = nil
            apply(to: controller, host: state.host, isPrivate: state.isPrivate, protectionPaused: state.protectionPaused, force: true)
        }
    }

    /// 차단 목록이 준비될 때까지 최대 `timeout` 기다린다 (첫 페이지에 광고가 보이지 않도록).
    /// 광고 목록만 붙으면 된다: 추적기·쿠키 배너 목록은 준비되는 대로 붙는다(처음 설치 때 이동마다 더 기다리지 않게, 12/3).
    func waitUntilReady(timeout: Duration) async {
        guard !isReady, !isAdsReady, !isFinished else { return }
        let deadline = ContinuousClock.now + timeout
        while !isReady && !isAdsReady && !isFinished && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - 적용

    func register(_ controller: WKUserContentController, isPrivate: Bool) {
        controllers.add(controller)
        apply(to: controller, host: nil, isPrivate: isPrivate)
    }

    /// 사이트별 설정을 반영해 규칙을 붙이거나 뗀다. 메인 프레임 이동 직전에 호출.
    /// 마지막으로 적용한 사이트를 기억해 두고, 목록이 준비되거나 설정이 바뀌어 다시 붙일 때도 그 사이트의 예외를 지킨다.
    func apply(to controller: WKUserContentController, host: String?, isPrivate: Bool, protectionPaused: Bool = false, force: Bool = false) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-noRules") { return }
        #endif
        let state = state(for: controller)
        state.host = host
        state.isPrivate = isPrivate
        state.protectionPaused = protectionPaused
        let site = SiteSettings.shared
        // 유튜브 영상 광고는 규칙 목록이 아니라 스크립트로 막는다(YouTubeAds). 광고 목록과 같은 조건, 목록 준비와 상관없이.
        let protectionOn = !protectionPaused && (host.map { site.isProtectionOn($0, isPrivate: isPrivate) } ?? true)
        YouTubeAds.sync(controller, enabled: protectionOn && Kind.ads.isEnabled)
        guard isReady || force || !lists.isEmpty || userList != nil else { return }
        var kinds: [Kind] = []
        if protectionOn {
            if Kind.ads.isEnabled { kinds.append(.ads) }
            if Kind.privacy.isEnabled { kinds.append(.privacy) }
        }
        if Kind.cookies.isEnabled, host.map({ site.isCookieBannerHidingOn($0, isPrivate: isPrivate) }) ?? true {
            kinds.append(.cookies)
        }

        let key = kinds.filter { lists[$0] != nil }.map(\.rawValue).joined(separator: ",") + "|user\(userListVersion)"
        #if DEBUG
        NSLog("[ContentBlocker] apply host=%@ key=%@ prev=%@", host ?? "nil", key, state.key ?? "nil")
        #endif
        guard state.key != key else { return }
        state.key = key
        controller.removeAllContentRuleLists()
        for kind in kinds {
            if let list = lists[kind] { controller.add(list) }
        }
        if let userList { controller.add(userList) }
    }

    /// 숨긴 요소 목록이 바뀌면 다시 컴파일해 모든 탭에 붙인다(다음 페이지 이동부터 반영).
    @discardableResult
    func rebuildUserRules(reapply: Bool = true) async -> Bool {
        guard let store = WKContentRuleListStore.default() else { return false }
        if let json = HiddenElements.shared.ruleListJSON() {
            do {
                userList = try await store.compileContentRuleList(forIdentifier: Self.userListIdentifier, encodedContentRuleList: json)
            } catch {
                #if DEBUG
                NSLog("[ContentBlocker] user rules compile failed: %@", String(describing: error))
                #endif
                return false
            }
        } else {
            userList = nil
            try? await store.removeContentRuleList(forIdentifier: Self.userListIdentifier)
        }
        userListVersion += 1
        if reapply { applyToAll() }
        return true
    }

    /// 설정을 바꿨을 때: 모든 탭에 다시 적용(각 탭이 보고 있는 사이트의 예외 유지, 다음 페이지 이동부터 반영).
    func reapplyAll() {
        applyToAll()
    }

    /// 요청 주소가 차단 목록 도메인(또는 그 하위 도메인)인지.
    func isBlockedHost(_ host: String) -> Bool {
        var candidate = Substring(host.lowercased())
        while true {
            if blockedHosts.contains(String(candidate)) { return true }
            guard let dot = candidate.firstIndex(of: ".") else { return false }
            candidate = candidate[candidate.index(after: dot)...]
            if !candidate.contains(".") { return false }
        }
    }
}
