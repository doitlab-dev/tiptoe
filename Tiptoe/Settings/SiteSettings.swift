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
    /// 시크릿 탭에서 바꾼 값: 설정 키 → 호스트 → 켜짐 여부. 메모리에만 두고 마지막 시크릿 탭을 닫으면 지운다.
    private var privateOverrides: [String: [String: Bool]] = [:]

    private init() {
        let defaults = UserDefaults.standard
        protectionOff = Set(defaults.stringArray(forKey: Keys.protectionOff) ?? [])
        javaScriptOff = Set(defaults.stringArray(forKey: Keys.javaScriptOff) ?? [])
        cookieBannerHidingOff = Set(defaults.stringArray(forKey: Keys.cookieBannerHidingOff) ?? [])
    }

    private enum Keys {
        static let protectionOff = "site.protectionOff"
        static let javaScriptOff = "site.javaScriptOff"
        static let cookieBannerHidingOff = "site.cookieBannerHidingOff"
    }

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
        if isPrivate { privateOverrides[Keys.protectionOff, default: [:]][host] = on; return }
        update(&protectionOff, host, off: !on, key: Keys.protectionOff)
    }

    func setJavaScript(_ on: Bool, for host: String, isPrivate: Bool = false) {
        if isPrivate { privateOverrides[Keys.javaScriptOff, default: [:]][host] = on; return }
        update(&javaScriptOff, host, off: !on, key: Keys.javaScriptOff)
    }

    func setCookieBannerHiding(_ on: Bool, for host: String, isPrivate: Bool = false) {
        if isPrivate { privateOverrides[Keys.cookieBannerHidingOff, default: [:]][host] = on; return }
        update(&cookieBannerHidingOff, host, off: !on, key: Keys.cookieBannerHidingOff)
    }

    /// 마지막 시크릿 탭을 닫을 때.
    func clearPrivateSession() {
        privateOverrides = [:]
    }

    private func value(_ key: String, _ off: Set<String>, _ host: String, _ isPrivate: Bool) -> Bool {
        if isPrivate, let override = privateOverrides[key]?[host] { return override }
        return !off.contains(host)
    }

    /// 예외가 하나라도 있는 사이트 수 (설정 화면 표시용).
    var customizedHostCount: Int {
        protectionOff.union(javaScriptOff).union(cookieBannerHidingOff).count
    }

    private func update(_ set: inout Set<String>, _ host: String, off: Bool, key: String) {
        if off { set.insert(host) } else { set.remove(host) }
        UserDefaults.standard.set(Array(set).sorted(), forKey: key)
    }
}
