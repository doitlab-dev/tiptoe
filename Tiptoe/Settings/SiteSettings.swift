import Foundation
import Observation

/// 사이트(호스트)별 설정. 기본값은 모두 "켜짐"이고, 끈 호스트만 저장한다.
@MainActor
@Observable
final class SiteSettings {
    static let shared = SiteSettings()

    private(set) var protectionOff: Set<String>
    private(set) var javaScriptOff: Set<String>
    private(set) var cookieBannerHidingOff: Set<String>
    /// 흔적 지우기에서 지킬 사이트(쿠키·로그인 유지). 이것만 "켠" 호스트를 저장한다.
    private(set) var keptOnErase: Set<String>
    /// 다크 모드를 켠 사이트(호스트). 기본은 꺼짐이라 "켠" 호스트를 저장한다(`PageDarkMode`).
    private(set) var darkModeOn: Set<String>
    /// 시크릿 탭에서 바꾼 값: 설정 키 → 호스트 → 켜짐 여부. 메모리에만 두고 마지막 시크릿 탭을 닫으면 지운다.
    private var privateOverrides: [String: [String: Bool]] = [:]

    private init() {
        let defaults = UserDefaults.standard
        protectionOff = Set(defaults.stringArray(forKey: Keys.protectionOff) ?? [])
        javaScriptOff = Set(defaults.stringArray(forKey: Keys.javaScriptOff) ?? [])
        cookieBannerHidingOff = Set(defaults.stringArray(forKey: Keys.cookieBannerHidingOff) ?? [])
        keptOnErase = Set((defaults.stringArray(forKey: Keys.keptOnErase) ?? []).map(Self.siteKey))
        darkModeOn = Set(defaults.stringArray(forKey: Keys.darkModeOn) ?? [])
    }

    private enum Keys {
        static let protectionOff = "site.protectionOff"
        static let javaScriptOff = "site.javaScriptOff"
        static let cookieBannerHidingOff = "site.cookieBannerHidingOff"
        static let keptOnErase = "site.keptOnErase"
        static let pageZoom = "site.pageZoom"
        static let darkModeOn = "site.darkModeOn"
    }

    /// 흔적 지우기에서 이 사이트 데이터를 지킬지. 대표 도메인(naver.com) 단위로 본다:
    /// m.naver.com에서 켜면 naver.com과 그 하위 도메인(blog.naver.com 등)을 모두 지킨다(로그인 쿠키가 naver.com에 있다).
    /// WKWebsiteDataRecord.displayName도 대표 도메인이다.
    func isKeptOnErase(_ host: String) -> Bool {
        let key = Self.siteKey(host)
        return keptOnErase.contains(key) || keptOnErase.contains { host.lowercased().hasSuffix("." + $0) }
    }

    func setKeptOnErase(_ keep: Bool, for host: String) {
        update(&keptOnErase, Self.siteKey(host), off: keep, key: Keys.keptOnErase)
    }

    /// 대표 도메인: 끝 두 마디(naver.com). co.kr·github.io처럼 끝 두 마디가 공용인 경우는 세 마디.
    /// (전체 공개 접미사 목록 대신 자주 쓰는 것만. 모르는 곳은 두 마디로 보아 조금 넓게 지킨다.)
    static func siteKey(_ host: String) -> String {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        // IP 주소는 그대로.
        if labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) || host.contains(":") { return host.lowercased() }
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        let take = sharedSuffixes.contains(lastTwo) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    private static let sharedSuffixes: Set<String> = [
        "co.kr", "or.kr", "go.kr", "ac.kr", "ne.kr", "re.kr", "pe.kr", "ms.kr", "hs.kr", "es.kr", "sc.kr",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "co.uk", "org.uk", "ac.uk", "com.au", "net.au", "com.cn", "com.tw", "com.hk",
        "github.io", "gitlab.io", "vercel.app", "netlify.app", "pages.dev", "web.app", "firebaseapp.com",
        "herokuapp.com", "blogspot.com", "azurewebsites.net", "cloudfront.net", "workers.dev",
    ]

    func isProtectionOn(_ host: String, isPrivate: Bool = false) -> Bool {
        value(Keys.protectionOff, protectionOff, host, isPrivate)
    }
    func isJavaScriptOn(_ host: String, isPrivate: Bool = false) -> Bool {
        value(Keys.javaScriptOff, javaScriptOff, host, isPrivate)
    }
    func isCookieBannerHidingOn(_ host: String, isPrivate: Bool = false) -> Bool {
        value(Keys.cookieBannerHidingOff, cookieBannerHidingOff, host, isPrivate)
    }

    func setProtection(_ on: Bool, for host: String, isPrivate: Bool = false) {
        let host = host.lowercased()
        if isPrivate { privateOverrides[Keys.protectionOff, default: [:]][host] = on; return }
        update(&protectionOff, host, off: !on, key: Keys.protectionOff)
    }

    func setJavaScript(_ on: Bool, for host: String, isPrivate: Bool = false) {
        let host = host.lowercased()
        if isPrivate { privateOverrides[Keys.javaScriptOff, default: [:]][host] = on; return }
        update(&javaScriptOff, host, off: !on, key: Keys.javaScriptOff)
    }

    func setCookieBannerHiding(_ on: Bool, for host: String, isPrivate: Bool = false) {
        let host = host.lowercased()
        if isPrivate { privateOverrides[Keys.cookieBannerHidingOff, default: [:]][host] = on; return }
        update(&cookieBannerHidingOff, host, off: !on, key: Keys.cookieBannerHidingOff)
    }

    /// 사이트별 다크 모드. 시크릿 탭에서 바꾼 값은 다른 설정처럼 메모리에만 둔다.
    func isDarkModeOn(_ host: String, isPrivate: Bool = false) -> Bool {
        let host = host.lowercased()
        if isPrivate, let override = privateOverrides[Keys.darkModeOn]?[host] { return override }
        return darkModeOn.contains(host)
    }

    func setDarkMode(_ on: Bool, for host: String, isPrivate: Bool = false) {
        let host = host.lowercased()
        if isPrivate { privateOverrides[Keys.darkModeOn, default: [:]][host] = on; return }
        update(&darkModeOn, host, off: on, key: Keys.darkModeOn)
    }

    // MARK: 사이트별 확대(텍스트 크기)

    /// 호스트 → 확대 배율(100%가 아닌 것만). 시크릿 탭에서 바꾼 값은 메모리에만.
    private var privateZoom: [String: Double] = [:]

    func pageZoom(for host: String, isPrivate: Bool) -> Double {
        let host = host.lowercased()
        if isPrivate, let zoom = privateZoom[host] { return zoom }
        return (UserDefaults.standard.dictionary(forKey: Keys.pageZoom)?[host] as? Double) ?? 1.0
    }

    func setPageZoom(_ zoom: Double, for host: String, isPrivate: Bool) {
        let host = host.lowercased()
        if isPrivate { privateZoom[host] = zoom; return }
        var all = UserDefaults.standard.dictionary(forKey: Keys.pageZoom) ?? [:]
        all[host] = abs(zoom - 1.0) < 0.01 ? nil : zoom
        UserDefaults.standard.set(all, forKey: Keys.pageZoom)
    }

    /// 설정 동기화로 값이 바뀌었을 때 다시 읽는다(`SettingsSync`).
    func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        protectionOff = Set(defaults.stringArray(forKey: Keys.protectionOff) ?? [])
        javaScriptOff = Set(defaults.stringArray(forKey: Keys.javaScriptOff) ?? [])
        cookieBannerHidingOff = Set(defaults.stringArray(forKey: Keys.cookieBannerHidingOff) ?? [])
        keptOnErase = Set((defaults.stringArray(forKey: Keys.keptOnErase) ?? []).map(Self.siteKey))
        darkModeOn = Set(defaults.stringArray(forKey: Keys.darkModeOn) ?? [])
    }

    /// 마지막 시크릿 탭을 닫을 때.
    func clearPrivateSession() {
        privateOverrides = [:]
        privateZoom = [:]
    }

    private func value(_ key: String, _ off: Set<String>, _ host: String, _ isPrivate: Bool) -> Bool {
        let host = host.lowercased()
        if isPrivate, let override = privateOverrides[key]?[host] { return override }
        return !off.contains(host)
    }

    /// 예외가 하나라도 있는 사이트 수 (설정 화면 표시용).
    var customizedHostCount: Int {
        protectionOff.union(javaScriptOff).union(cookieBannerHidingOff).union(darkModeOn).count
    }

    private func update(_ set: inout Set<String>, _ host: String, off: Bool, key: String) {
        if off { set.insert(host) } else { set.remove(host) }
        UserDefaults.standard.set(Array(set).sorted(), forKey: key)
    }
}
