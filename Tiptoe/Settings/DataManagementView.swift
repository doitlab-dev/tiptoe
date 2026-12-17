import SwiftUI
import WebKit

/// 설정 > 데이터 관리: 기기에 남은 기록·쿠키·캐시를 보고 지운다.
struct DataManagementView: View {
    @Environment(LibraryStore.self) private var library
    @State private var siteRecords: [WKWebsiteDataRecord] = []
    @State private var faviconBytes = 0
    @State private var isLoading = true
    @State private var pending: Action?
    @State private var doneMessage: String?

    enum Action: String, Identifiable {
        case historyHour, historyToday, historyAll, siteData, cache, favicons, stats, everything
        var id: String { rawValue }

        var title: String {
            switch self {
            case .historyHour: "지난 1시간 기록을 지울까요?"
            case .historyToday: "오늘 기록을 지울까요?"
            case .historyAll: "모든 방문 기록을 지울까요?"
            case .siteData: "모든 쿠키와 사이트 데이터를 지울까요?"
            case .cache: "캐시를 지울까요?"
            case .favicons: "저장한 파비콘을 지울까요?"
            case .stats: "보호 통계를 초기화할까요?"
            case .everything: "모든 데이터를 지울까요?"
            }
        }

        var detail: String {
            switch self {
            case .siteData: "대부분의 사이트에서 로그아웃돼요."
            case .cache: "로그인은 유지돼요. 페이지가 처음 한 번은 느리게 열릴 수 있어요."
            case .everything: "방문 기록, 쿠키, 사이트 데이터, 캐시, 파비콘, 보호 통계를 모두 지워요. 북마크와 열린 탭은 남아요."
            default: ""
            }
        }
    }

    private var store: WKWebsiteDataStore { .default() }

    var body: some View {
        List {
            Section("기기에 남은 데이터") {
                LabeledContent("방문 기록", value: "\(library.history.count.formatted())개")
                LabeledContent("데이터가 있는 사이트") {
                    if isLoading { ProgressView() } else { Text("\(siteRecords.count)곳") }
                }
                LabeledContent("파비콘", value: ByteCountFormatter.string(fromByteCount: Int64(faviconBytes), countStyle: .file))
                LabeledContent("이번 주 보호 통계", value: "\(ProtectionStats.shared.weekTotal.formatted())개")
            }

            Section {
                Menu {
                    Button("지난 1시간") { pending = .historyHour }
                    Button("오늘") { pending = .historyToday }
                    Button("전체") { pending = .historyAll }
                } label: {
                    Label("방문 기록 지우기", systemImage: "clock.arrow.circlepath")
                }
                .disabled(library.history.isEmpty)
                Button { pending = .siteData } label: { Label("쿠키와 사이트 데이터 지우기", systemImage: "globe") }
                Button { pending = .cache } label: { Label("캐시만 지우기", systemImage: "internaldrive") }
                Button { pending = .favicons } label: { Label("파비콘 지우기", systemImage: "photo.on.rectangle") }
                Button { pending = .stats } label: { Label("보호 통계 초기화", systemImage: "chart.bar") }
            } footer: {
                Text("시크릿 탭의 데이터는 시크릿 탭을 모두 닫으면 자동으로 지워져서 여기에 나오지 않아요.")
            }

            Section {
                Button(role: .destructive) { pending = .everything } label: {
                    Label("모두 지우기", systemImage: "trash")
                }
            }

            let kept = SiteSettings.shared.keptOnErase.sorted()
            if !kept.isEmpty {
                Section {
                    ForEach(kept, id: \.self) { host in
                        Text(host)
                            .swipeActions {
                                Button("빼기", role: .destructive) { SiteSettings.shared.setKeptOnErase(false, for: host) }
                            }
                    }
                } header: {
                    Text("흔적 지우기에서 지킬 사이트")
                } footer: {
                    Text("메뉴 > 흔적 지우기를 해도 이 사이트들의 로그인은 남아요. 사이트 보호 화면에서 추가할 수 있어요.")
                }
            }

            if !siteRecords.isEmpty {
                Section("사이트별 데이터") {
                    ForEach(siteRecords, id: \.displayName) { record in
                        LabeledContent(record.displayName) {
                            Text(describe(record))
                        }
                        .swipeActions {
                            Button("삭제", role: .destructive) {
                                Task { await remove(record) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("데이터 관리")
        .task { await refresh() }
        .confirmationDialog(pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { action in
            Button("지우기", role: .destructive) {
                Task { await perform(action) }
            }
        } message: { action in
            if !action.detail.isEmpty { Text(action.detail) }
        }
        .alert(doneMessage ?? "", isPresented: Binding(get: { doneMessage != nil }, set: { if !$0 { doneMessage = nil } })) {
            Button("확인") {}
        }
    }

    private func refresh() async {
        var records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        // 로그인 따로 쓰는 그룹에만 있는 사이트도 목록에 넣는다(같은 이름은 한 줄, 지우면 모든 저장소에서, 12/17 리뷰).
        var seen = Set(records.map(\.displayName))
        for record in await IsolatedStores.allRecords() where seen.insert(record.displayName).inserted { records.append(record) }
        siteRecords = records.sorted { $0.displayName < $1.displayName }
        faviconBytes = FaviconLoader.shared.diskUsage()
        isLoading = false
    }

    private func remove(_ record: WKWebsiteDataRecord) async {
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: [record])
        await IsolatedStores.removeSite(named: [record.displayName])
        await refresh()
    }

    private func describe(_ record: WKWebsiteDataRecord) -> String {
        let types = record.dataTypes
        var parts: [String] = []
        if types.contains(WKWebsiteDataTypeCookies) { parts.append("쿠키") }
        if types.contains(WKWebsiteDataTypeDiskCache) || types.contains(WKWebsiteDataTypeMemoryCache) { parts.append("캐시") }
        if types.contains(WKWebsiteDataTypeLocalStorage) || types.contains(WKWebsiteDataTypeIndexedDBDatabases) { parts.append("저장소") }
        return parts.isEmpty ? "기타" : parts.joined(separator: " · ")
    }

    private func perform(_ action: Action) async {
        let calendar = Calendar.current
        switch action {
        case .historyHour: library.clearHistory(since: Date().addingTimeInterval(-3600))
        case .historyToday: library.clearHistory(since: calendar.startOfDay(for: Date()))
        case .historyAll: library.clearHistory(since: nil)
        case .siteData:
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            await IsolatedStores.eraseAll()
        case .cache:
            await store.removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache],
                                   modifiedSince: .distantPast)
            await IsolatedStores.clearAllCaches()
            TabSnapshots.removeAll()  // 탭 화면 미리보기 그림
        case .favicons: FaviconLoader.shared.clearDiskCache()
        case .stats: ProtectionStats.shared.reset()
        case .everything:
            // 열린 시크릿 탭의 쿠키·사이트 데이터도 지운다("모두 지우기", 12/10 보안 리포트 M15).
            await BrowserTab.clearPrivateSessionData()
            library.clearHistory(since: nil)
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            await IsolatedStores.eraseAll()
            FaviconLoader.shared.clearDiskCache()
            ProtectionStats.shared.reset()
            TabSnapshots.removeAll()
            // 앱 열기를 "항상 허용"한 사이트 목록도 방문 흔적이라 함께 지운다.
            UserDefaults.standard.removeObject(forKey: SettingsKey.appOpenAllowedHosts)
        }
        await refresh()
        doneMessage = "지웠어요"
    }
}

/// 설정 > 사이트별 설정: 보호·JavaScript·쿠키 배너 예외를 둔 사이트 목록.
struct SiteSettingsListView: View {
    private let settings = SiteSettings.shared

    private var hosts: [String] {
        Array(settings.protectionOff.union(settings.javaScriptOff).union(settings.cookieBannerHidingOff).union(settings.darkModeOn)).sorted()
    }

    var body: some View {
        List {
            if hosts.isEmpty {
                ContentUnavailableView("예외로 둔 사이트가 없어요", systemImage: "globe",
                                       description: Text("메뉴 > 사이트 보호에서 사이트별로 보호·JavaScript·쿠키 배너를 끌 수 있어요."))
                    .listRowBackground(Color.clear)
            }
            ForEach(hosts, id: \.self) { host in
                VStack(alignment: .leading, spacing: 3) {
                    Text(host)
                    Text(summary(for: host)).font(.footnote).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("기본값으로") { reset(host) }
                        .tint(.tiptoeAccent)
                }
            }
        }
        .navigationTitle("사이트별 설정")
    }

    private func summary(for host: String) -> String {
        var off: [String] = []
        if !settings.isProtectionOn(host) { off.append("보호") }
        if !settings.isJavaScriptOn(host) { off.append("JavaScript") }
        if !settings.isCookieBannerHidingOn(host) { off.append("쿠키 배너 숨기기") }
        var parts: [String] = []
        if !off.isEmpty { parts.append(off.joined(separator: " · ") + " 꺼짐") }
        if settings.isDarkModeOn(host) { parts.append("다크 모드 켜짐") }
        return parts.joined(separator: " / ")
    }

    private func reset(_ host: String) {
        settings.setProtection(true, for: host)
        settings.setJavaScript(true, for: host)
        settings.setCookieBannerHiding(true, for: host)
        settings.setDarkMode(false, for: host)
        ContentBlocker.shared.reapplyAll()
    }
}
