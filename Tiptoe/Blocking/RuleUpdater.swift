import CryptoKit
import Foundation

/// 차단 목록 원격 갱신. 정적 파일(목록 JSON + manifest)만 받아 오고, 실행 코드는 받지 않는다(App Store 가이드라인 2.5.2).
///
/// - 하루 한 번까지, 앱을 켜거나 앞으로 가져올 때 manifest를 확인한다. 쿠키·캐시 없는 세션, 추가 헤더 없음.
/// - 받은 목록은 sha256을 확인한 뒤 Application Support/Rules에 둔다. 앱에 든 목록보다 새로울 때만 쓴다
///   (앱을 업데이트해 더 새 목록이 들어오면 앱 것을 쓴다).
/// - 유튜브 광고 정리 키(문자열 배열)도 manifest에 들어 있다(`YouTubeAds`).
/// - 설정 > 콘텐츠 차단 > 차단 목록 자동 갱신으로 끌 수 있다.
@MainActor
enum RuleUpdater {
    /// 정적 호스팅 주소 (두잇랩 홈페이지). 끝에 /.
    static var baseURL: URL {
        #if DEBUG
        // 시험용: -rulesBaseURL http://localhost:8765/
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-rulesBaseURL"), i + 1 < args.count, let url = URL(string: args[i + 1]) { return url }
        #endif
        return URL(string: "https://doitlab.dev/products/tiptoe/rules/")!
    }
    static let manifestName = "manifest.json"
    /// manifest 서명(Ed25519) 확인용 공개 키. 개인 키는 개발자 컴퓨터에만 있다(tools/blocklists/sign.swift).
    /// 서버나 전송 구간이 뚫려도 이 키로 서명되지 않은 목록은 쓰지 않는다(12/10 보안 리포트 H2).
    static let signingPublicKey = "Nova8GwClpqbixfvncjNOwZDJdfzuSUYNCXsu5louHQ="
    private static let checkInterval: TimeInterval = 24 * 3600

    struct Manifest: Codable {
        struct List: Codable {
            /// 목록 버전(생성 시각 yyyyMMddHHmm로 시작).
            let version: String
            let file: String
            let sha256: String
            /// 앱 캐시 이름에 쓰는 내용 해시(convert.py와 같은 앞 16자리).
            let hash: String
            let rules: Int
        }
        struct YouTube: Codable {
            let keys: [String]
            let messageKeys: [String]
        }
        let schema: Int
        /// 묶은 시각(yyyyMMddHHmm). 유튜브 키만 바꿔 다시 올릴 때도 새 것으로 알아보게.
        let published: String?
        let lists: [String: List]
        let blockedHosts: List?
        let youtube: YouTube?
    }

    static var isEnabled: Bool { SettingsKey.bool(SettingsKey.autoUpdateRules) }

    // MARK: 저장 위치

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Rules", directoryHint: .isDirectory)
    }

    private static var savedManifestURL: URL { folder.appending(path: manifestName) }

    /// 받아 둔 manifest(파일이 모두 검증된 것만 저장한다). 페이지 이동마다 읽히므로 메모리에 둔다.
    private static var manifestCache: (loaded: Bool, value: Manifest?) = (false, nil)
    static var savedManifest: Manifest? {
        if manifestCache.loaded { return manifestCache.value }
        let value = (try? Data(contentsOf: savedManifestURL)).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
        manifestCache = (true, value)
        return value
    }

    /// 받을 수 있는 파일 이름(이 밖의 이름은 거절).
    private static let allowedFiles: [String: String] = [
        "ads": "ads.json", "privacy": "privacy.json", "cookies": "cookies.json", "blockedHosts": "blocked-hosts.txt",
    ]
    private static let maxFileSize = 40 * 1024 * 1024

    /// 앱에 든 목록 중 가장 새 버전(받은 manifest가 이보다 새로워야 도메인 목록·유튜브 키도 쓴다).
    private static let bundledStamp: Int = {
        guard let url = Bundle.main.url(forResource: "metadata", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let meta = try? JSONDecoder().decode([String: ContentBlocker.ListInfo].self, from: data) else { return 0 }
        return meta.values.map { versionStamp($0.version) }.max() ?? 0
    }()

    /// 받은 manifest 전체가 앱에 든 목록보다 새로운지.
    private static var manifestIsNewer: Bool {
        guard let manifest = savedManifest else { return false }
        let remote = (manifest.lists.values.map { versionStamp($0.version) } + [versionStamp(manifest.published ?? "")]).max() ?? 0
        return remote > bundledStamp
    }

    /// 받아 둔 목록 파일과 정보. 앱에 든 목록(`bundled`)보다 새로울 때만.
    static func downloadedList(_ name: String, newerThan bundled: ContentBlocker.ListInfo?) -> (url: URL, info: Manifest.List)? {
        guard isEnabled, let list = savedManifest?.lists[name] else { return nil }
        let url = folder.appending(path: list.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // 같은 내용이면 앱 것을 쓴다(캐시 이름도 같아 다시 컴파일하지 않음). 다르면 받은 것이 더 새로울 때만.
        if let bundled, bundled.hash == list.hash { return nil }
        if let bundled, versionStamp(bundled.version) >= versionStamp(list.version) { return nil }
        return (url, list)
    }

    static func downloadedBlockedHosts() -> URL? {
        guard isEnabled, manifestIsNewer, let list = savedManifest?.blockedHosts else { return nil }
        let url = folder.appending(path: list.file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var youTubeKeys: [String]? { isEnabled && manifestIsNewer ? savedManifest?.youtube?.keys : nil }
    static var youTubeMessageKeys: [String]? { isEnabled && manifestIsNewer ? savedManifest?.youtube?.messageKeys : nil }

    /// 버전 문자열에서 날짜 숫자(yyyyMMddHHmm, 12자리 이상 연속 숫자의 앞 12자리)를 찾아 가장 큰 값.
    /// "202611241144+unbreak202612070000"처럼 합친 버전도 읽는다. 날짜가 없으면 0.
    static func versionStamp(_ version: String) -> Int {
        var best = 0
        var digits = ""
        for ch in version + " " {
            if ch.isASCII && ch.isNumber { digits.append(ch); continue }
            if digits.count >= 12, let value = Int(digits.prefix(12)) { best = max(best, value) }
            digits = ""
        }
        return best
    }

    // MARK: 확인·받기

    /// 하루에 한 번까지 확인한다. 바뀐 목록이 있으면 받아서 검증·저장하고 true.
    @discardableResult
    static func checkIfNeeded(force: Bool = false) async -> Bool {
        guard isEnabled else { return false }
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: SettingsKey.rulesLastChecked) as? Date ?? .distantPast
        let lastAttempt = defaults.object(forKey: SettingsKey.rulesLastAttempt) as? Date ?? .distantPast
        // 성공은 하루에 한 번, 실패하면 한 시간 뒤 다시.
        guard force || (Date().timeIntervalSince(last) > checkInterval && Date().timeIntervalSince(lastAttempt) > 3600) else { return false }
        guard !isUpdating else { return false }
        isUpdating = true
        defer { isUpdating = false }
        defaults.set(Date(), forKey: SettingsKey.rulesLastAttempt)
        do {
            let changed = try await update()
            defaults.set(Date(), forKey: SettingsKey.rulesLastChecked)
            return changed
        } catch {
            #if DEBUG
            NSLog("[RuleUpdater] failed: %@", String(describing: error))
            #endif
            return false
        }
    }

    private static var isUpdating = false

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    private static func update() async throws -> Bool {
        let (data, response) = try await session.data(from: baseURL.appending(path: manifestName))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 64 * 1024 else { return false }
        // 서명 확인: manifest.json.sig가 개발자 키로 만든 서명이어야 한다.
        let (sigData, sigResponse) = try await session.data(from: baseURL.appending(path: manifestName + ".sig"))
        guard (sigResponse as? HTTPURLResponse)?.statusCode == 200, sigData.count <= 1024,
              let sigText = String(data: sigData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let signature = Data(base64Encoded: sigText),
              let keyData = Data(base64Encoded: signingPublicKey),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              publicKey.isValidSignature(signature, for: data) else {
            throw URLError(.secureConnectionFailed)
        }
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        #if DEBUG
        NSLog("[RuleUpdater] manifest schema=%d lists=%d", manifest.schema, manifest.lists.count)
        #endif
        guard manifest.schema == 1 else { return false }
        let previous = savedManifest
        // 되돌리기 방지: 이미 받은 것보다 오래된 manifest는 쓰지 않는다(옛 목록으로 되돌리는 공격, M24).
        if let previous, versionStamp(manifest.published ?? "") < versionStamp(previous.published ?? "") { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // 파일 이름은 정해진 것만(경로 조작·manifest 덮어쓰기 방지).
        var files: [Manifest.List] = []
        for (name, list) in manifest.lists {
            guard allowedFiles[name] == list.file else { throw URLError(.badURL) }
            files.append(list)
        }
        if let hosts = manifest.blockedHosts {
            guard allowedFiles["blockedHosts"] == hosts.file else { throw URLError(.badURL) }
            files.append(hosts)
        }
        for list in files {
            let expected = list.sha256.lowercased()
            guard expected.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                  list.hash.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil else { throw URLError(.cannotDecodeContentData) }
            let target = folder.appending(path: list.file)
            if let existing = try? Data(contentsOf: target), sha256(existing) == expected { continue }
            let (body, fileResponse) = try await session.data(from: baseURL.appending(path: list.file))
            guard (fileResponse as? HTTPURLResponse)?.statusCode == 200, body.count <= maxFileSize, sha256(body) == expected else {
                throw URLError(.cannotDecodeContentData)
            }
            guard isEnabled else { return false }  // 받는 사이에 설정을 껐으면 버린다.
            try body.write(to: target, options: .atomic)
        }
        guard isEnabled else { return false }
        // 파일이 모두 검증된 뒤에 manifest를 바꾼다(중간에 실패하면 이전 것을 계속 쓴다).
        try data.write(to: savedManifestURL, options: .atomic)
        manifestCache = (true, manifest)
        // 더는 쓰지 않는 파일 정리
        let keep = Set(files.map(\.file) + [manifestName])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        let changed = previous.map { old in
            old.lists.mapValues(\.sha256) != manifest.lists.mapValues(\.sha256)
                || old.blockedHosts?.sha256 != manifest.blockedHosts?.sha256
                || old.youtube?.keys != manifest.youtube?.keys || old.youtube?.messageKeys != manifest.youtube?.messageKeys
        } ?? true
        #if DEBUG
        NSLog("[RuleUpdater] updated (changed=%@): %@", changed ? "yes" : "no", manifest.lists.map { "\($0.key)=\($0.value.version)" }.sorted().joined(separator: ","))
        #endif
        return changed
    }

    /// 받아 둔 목록을 모두 지운다(설정에서 끌 때).
    static func removeDownloaded() {
        try? FileManager.default.removeItem(at: folder)
        manifestCache = (true, nil)
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
