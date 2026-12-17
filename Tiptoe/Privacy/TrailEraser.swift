import Foundation
import UIKit
import WebKit

/// 흔적 지우기: 메뉴에서 한 번에 탭·방문 기록·쿠키·캐시를 지운다(DuckDuckGo의 Fire 버튼과 같은 역할).
/// 북마크·바로가기·설정·받은 파일은 남긴다. "지킬 사이트"로 정한 곳의 쿠키·사이트 데이터는 남겨 로그인이 유지된다.
@MainActor
enum TrailEraser {
    enum Scope {
        /// 탭까지 모두 닫고 지운다.
        case everything
        /// 열린 탭은 두고 데이터만 지운다.
        case dataOnly
    }

    static func erase(_ scope: Scope, tabs: TabStore, library: LibraryStore) async {
        if scope == .everything {
            tabs.closeAllForErase()
            TabSnapshots.removeAll()
        } else {
            // 탭은 두되 시크릿 세션의 쿠키·사이트 데이터와 시크릿에서 쌓인 흔적도 지운다. 탭 미리보기 그림도(L3).
            await BrowserTab.clearPrivateSessionData()
            TabSnapshots.removeAll()
        }
        library.clearHistory(since: nil)
        tabs.clearRecentlyClosed()
        // 막은 도메인 목록은 어떤 사이트를 다녔는지 짐작하게 하므로 같이 지운다(숫자 통계는 남긴다, 12/17 리뷰).
        ProtectionStats.shared.clearDomains()

        let store = WKWebsiteDataStore.default()
        let kept = SiteSettings.shared
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let toRemove = records.filter { !kept.isKeptOnErase($0.displayName) }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: toRemove)
        // 로그인 따로 쓰는 그룹의 저장소도 같은 기준으로(지킬 사이트는 남긴다).
        await tabs.eraseIsolatedStores { kept.isKeptOnErase($0) }
        // 지킨 사이트도 캐시는 지운다(로그인과 상관없음).
        await store.removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache],
                               modifiedSince: .distantPast)

        FaviconLoader.shared.clearDiskCache()
        // 앱 열기를 "항상 허용"한 사이트 목록도 방문 흔적이라 함께 지운다(데이터 관리 > 모두 지우기와 같게).
        UserDefaults.standard.removeObject(forKey: SettingsKey.appOpenAllowedHosts)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
