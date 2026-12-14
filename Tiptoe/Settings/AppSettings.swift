import SwiftUI
import UIKit

/// UserDefaults 키 모음. 화면에서는 @AppStorage로 쓴다.
enum SettingsKey {
    static let searchEngine = "settings.searchEngine"
    static let addressBarPosition = "settings.addressBarPosition"
    static let barScrollBehavior = "settings.barScrollBehavior"
    static let appearance = "settings.appearance"
    static let tabsLayout = "tabs.layout"
    static let blockAds = "settings.blockAds"
    static let blockTrackers = "settings.blockTrackers"
    static let hideCookieBanners = "settings.hideCookieBanners"
    static let stripTrackingParameters = "settings.stripTrackingParameters"
    static let appLock = "settings.appLock"
    static let iCloudSync = "settings.iCloudSync"
    static let storesSplit = "data.storesSplit"
    static let autoUpdateRules = "settings.autoUpdateRules"
    static let rulesLastChecked = "rules.lastChecked"
    static let rulesLastAttempt = "rules.lastAttempt"
    static let customSearchName = "settings.customSearchName"
    static let customSearchTemplate = "settings.customSearchTemplate"
    static let httpsOnly = "settings.httpsOnly"
    static let safeBrowsing = "settings.safeBrowsing"
    static let backgroundPlayback = "settings.backgroundPlayback"
    static let closePrivateTabsOnExit = "settings.closePrivateTabsOnExit"
    static let appOpenAllowedHosts = "settings.appOpenAllowedHosts"
    static let newTabBehavior = "settings.newTabBehavior"
    static let homepageKind = "settings.homepageKind"
    static let homepageURL = "settings.homepageURL"
    static let newTabShowsFavorites = "settings.newTab.favorites"
    static let newTabShowsProtection = "settings.newTab.protection"
    static let newTabShowsRecent = "settings.newTab.recent"
    static let staleTabThreshold = "settings.staleTabThreshold"
    static let staleBannerLastShown = "staleTabs.lastShown"

    /// 기본값이 true인 설정을 읽는다 (@AppStorage 밖에서 쓸 때).
    static func bool(_ key: String, default value: Bool = true) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo, startpage, braveSearch, ecosia, google, bing, naver, custom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .startpage: "Startpage"
        case .braveSearch: "Brave Search"
        case .ecosia: "Ecosia"
        case .google: "Google"
        case .bing: "Bing"
        case .naver: "네이버"
        case .custom:
            UserDefaults.standard.string(forKey: SettingsKey.customSearchName).flatMap { $0.isEmpty ? nil : $0 } ?? "직접 입력"
        }
    }

    /// 검색 주소 틀. 검색어 자리는 `%s`.
    var template: String {
        switch self {
        case .duckDuckGo: "https://duckduckgo.com/?q=%s"
        case .startpage: "https://www.startpage.com/do/search?q=%s"
        case .braveSearch: "https://search.brave.com/search?q=%s"
        case .ecosia: "https://www.ecosia.org/search?q=%s"
        case .google: "https://www.google.com/search?q=%s"
        case .bing: "https://www.bing.com/search?q=%s"
        case .naver: "https://search.naver.com/search.naver?query=%s"
        case .custom: UserDefaults.standard.string(forKey: SettingsKey.customSearchTemplate) ?? ""
        }
    }

    /// 검색어 앞까지의 주소. 주소가 이 검색엔진 결과인지 알아볼 때 쓴다.
    var searchURL: String {
        template.components(separatedBy: "%s").first ?? template
    }

    /// 직접 입력한 주소 틀이 쓸 수 있는지: http(s) 주소이고 `%s`가 있어야 한다.
    static func isValidTemplate(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("%s"), let url = URL(string: trimmed.replacingOccurrences(of: "%s", with: "test")),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = url.host() else { return false }
        // 검색어가 평문으로 가지 않게 http는 내부망(내 SearXNG 등)에서만 허용한다(L4).
        if scheme == "http" { return MainActor.assumeIsolated { HTTPSUpgrade.isLocal(host.lowercased()) } }
        return true
    }

    static var current: SearchEngine {
        let engine = SearchEngine(rawValue: UserDefaults.standard.string(forKey: SettingsKey.searchEngine) ?? "") ?? .duckDuckGo
        // 직접 입력을 골랐는데 주소 틀이 비었거나 잘못됐으면 기본값으로.
        if engine == .custom, !isValidTemplate(engine.template) { return .duckDuckGo }
        return engine
    }
}

enum AddressBarPosition: String, CaseIterable, Identifiable {
    case bottom, top
    var id: String { rawValue }
    var label: String { self == .bottom ? "아래" : "위" }
}

/// 아래로 스크롤할 때 주소창: 완전히 숨기기 / 사이트 주소만 작게 남기기(사파리처럼).
enum BarScrollBehavior: String, CaseIterable, Identifiable {
    case hide, compact
    var id: String { rawValue }
    var label: String { self == .hide ? "숨기기" : "작은 주소 표시" }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "시스템"
        case .light: "라이트"
        case .dark: "다크"
        }
    }
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// 새 탭을 열 때 보여줄 것.
enum NewTabBehavior: String, CaseIterable, Identifiable {
    case startPage, blank, homepage
    var id: String { rawValue }
    var label: String {
        switch self {
        case .startPage: "새 탭 페이지"
        case .blank: "빈 페이지"
        case .homepage: "홈페이지"
        }
    }

    static var current: NewTabBehavior {
        NewTabBehavior(rawValue: UserDefaults.standard.string(forKey: SettingsKey.newTabBehavior) ?? "") ?? .startPage
    }
}

enum HomepageKind: String, CaseIterable, Identifiable {
    case startPage, website
    var id: String { rawValue }
    var label: String { self == .startPage ? "새 탭 페이지" : "웹사이트" }
}

enum Homepage {
    /// 웹사이트로 지정한 홈페이지 주소. 새 탭 페이지로 두었으면 nil.
    static var url: URL? {
        let defaults = UserDefaults.standard
        guard HomepageKind(rawValue: defaults.string(forKey: SettingsKey.homepageKind) ?? "") == .website,
              let string = defaults.string(forKey: SettingsKey.homepageURL), !string.isEmpty else { return nil }
        return URL(string: string)
    }

    /// 새 탭에 바로 열 주소 (설정이 "홈페이지"이고 홈페이지가 웹사이트일 때만).
    static var urlForNewTab: URL? {
        NewTabBehavior.current == .homepage ? url : nil
    }
}

/// "오래 안 본 탭" 기준.
enum StaleTabThreshold: String, CaseIterable, Identifiable {
    case off, day, week, twoWeeks, month
    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "끔"
        case .day: "1일"
        case .week: "1주"
        case .twoWeeks: "2주"
        case .month: "1달"
        }
    }

    /// 배너 문구용 ("7일 넘게").
    var phrase: String {
        switch self {
        case .off: ""
        case .day: "하루 넘게"
        case .week: "일주일 넘게"
        case .twoWeeks: "2주 넘게"
        case .month: "한 달 넘게"
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .off: nil
        case .day: 86_400
        case .week: 7 * 86_400
        case .twoWeeks: 14 * 86_400
        case .month: 30 * 86_400
        }
    }

    static var current: StaleTabThreshold {
        StaleTabThreshold(rawValue: UserDefaults.standard.string(forKey: SettingsKey.staleTabThreshold) ?? "") ?? .week
    }
}
