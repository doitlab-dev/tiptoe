import Foundation
import WebKit

/// 탭 그룹별 로그인 격리: "로그인 따로 쓰기"를 켠 그룹은 그룹 id를 식별자로 하는 별도 웹 데이터 저장소
/// (`WKWebsiteDataStore(forIdentifier:)`, iOS 17+)를 쓴다. 쿠키·로컬 저장소·캐시가 다른 그룹·그룹 없는 탭과 섞이지 않아
/// 같은 사이트에 업무·개인 계정으로 동시에 로그인할 수 있다. 기기 안에만 있고 동기화하지 않는다.
@MainActor
enum IsolatedStores {
    static func store(for id: UUID) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: id)
    }

    /// 그룹 하나의 로그인·사이트 데이터를 모두 지운다(저장소는 남겨 다음에 다시 쓴다).
    static func clear(_ id: UUID) async {
        await store(for: id).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// 저장소를 통째로 지운다. 아직 쓰는 웹뷰가 있으면 실패하므로 내용을 먼저 비우고, 남은 껍데기는 다음 실행 때 정리한다.
    static func remove(_ id: UUID) async {
        await clear(id)
        try? await WKWebsiteDataStore.remove(forIdentifier: id)
    }

    /// 앱을 켤 때: 더 이상 어느 그룹(보관한 그룹 포함)도 쓰지 않는 저장소를 지운다.
    static func removeUnused(keeping ids: Set<UUID>) async {
        // WebKit을 먼저 깨운다(웹뷰·기본 저장소가 한 번도 안 만들어진 상태에서 목록을 물으면 크래시).
        _ = WKWebsiteDataStore.default()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers where !ids.contains(id) {
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }

    /// 흔적 지우기: 쓰는 저장소(`inUse`)는 `keep`(지킬 사이트)만 남기고 비우고, 안 쓰는 저장소는 통째로 지운다.
    static func eraseAll(inUse: Set<UUID>, keeping keep: (String) -> Bool) async {
        _ = WKWebsiteDataStore.default()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers {
            guard inUse.contains(id) else { await remove(id); continue }
            let store = store(for: id)
            let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
            let removing = records.filter { !keep($0.displayName) }
            if removing.count == records.count {
                // 남길 게 없으면 기록으로 안 보이는 데이터(HSTS 등)까지 전부(12/17 리뷰).
                await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            } else {
                await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: removing)
                await clearCache(id)
            }
        }
    }

    /// 데이터 관리 > 모두 지우기·사이트 데이터: 모든 격리 저장소를 통째로 비운다.
    static func eraseAll() async {
        _ = WKWebsiteDataStore.default()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers { await clear(id) }
    }

    /// 캐시만 지우기.
    static func clearAllCaches() async {
        _ = WKWebsiteDataStore.default()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers { await clearCache(id) }
    }

    private static func clearCache(_ id: UUID) async {
        await store(for: id).removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache],
                                        modifiedSince: .distantPast)
    }

    /// 데이터 관리 > 사이트별 삭제: 같은 이름(displayName)의 기록을 모든 격리 저장소에서도 지운다.
    static func removeSite(named names: Set<String>) async {
        _ = WKWebsiteDataStore.default()
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers {
            let store = store(for: id)
            let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
            let matching = records.filter { names.contains($0.displayName) }
            if !matching.isEmpty { await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: matching) }
        }
    }

    /// 데이터 관리 목록: 격리 저장소의 사이트 기록.
    static func allRecords() async -> [WKWebsiteDataRecord] {
        _ = WKWebsiteDataStore.default()
        var all: [WKWebsiteDataRecord] = []
        for id in await WKWebsiteDataStore.allDataStoreIdentifiers {
            all += await store(for: id).dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        }
        return all
    }
}
