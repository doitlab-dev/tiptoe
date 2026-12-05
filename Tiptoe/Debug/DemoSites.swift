#if DEBUG
import Foundation

/// 스토어 스크린샷용 가상 사이트 (`-demoSite`). 실제 회사의 상표·콘텐츠가 화면에 나오지 않게,
/// 페이지를 앱 안에서 만들어 가상의 주소로 띄운다.
@MainActor
enum DemoSites {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-demoSite") }

    struct Site {
        let host: String
        let brand: String
        let color: String
        let title: String
        let kicker: String
        let image: String
        let paragraphs: [String]
        var hasAd = false
    }

    static let sites: [Site] = [
        Site(host: "jumalsanhaeng.kr", brand: "주말산행", color: "#2C5E3F",
             title: "가을 북한산, 처음이라면 이 코스부터", kicker: "초보 코스 · 서울",
             image: "linear-gradient(175deg, #DCE8EE 0%, #DCE8EE 45%, #7C9A82 45%, #C9783E 75%, #8E4B2A 100%)",
             paragraphs: [
                "북한산은 서울 어디서나 지하철로 닿는 산이지만, 처음 오르는 사람에게 백운대 코스는 생각보다 가파르다. 이번 주말에는 우이동에서 출발해 하루재를 넘는 길로 천천히 올랐다.",
                "출발은 아침 8시. 도선사 주차장까지는 버스로 가고, 거기서부터는 계속 돌계단이다. 무릎이 약하다면 스틱을 꼭 챙기자.",
                "하루재를 지나면 인수봉이 정면으로 보인다. 바위에 붙어 있는 클라이머들을 구경하며 쉬어 가기 좋은 곳이다.",
                "정상 직전 구간은 쇠줄을 잡고 오르는 바위길이다. 사람이 몰리는 주말 오전에는 오르내리는 줄이 엇갈려 한참 기다려야 한다.",
             ], hasAd: true),
        Site(host: "park-guide.kr", brand: "국립공원 안내", color: "#2B5A9E",
             title: "탐방로 통제 및 개방 현황", kicker: "공지 · 11월",
             image: "linear-gradient(160deg, #C9D8EA, #8FA9C9)",
             paragraphs: ["동절기 일부 탐방로는 일몰 2시간 전부터 입산이 제한됩니다. 방문 전 통제 현황을 확인하세요.",
                          "결빙 구간에는 아이젠을 착용하고, 정해진 탐방로를 벗어나지 마세요."]),
        Site(host: "gearnote.kr", brand: "GEAR NOTE", color: "#B5530B",
             title: "초겨울 등산복 레이어링 정리", kicker: "장비 · 가이드",
             image: "linear-gradient(160deg, #EAD9C6, #C8A27C)",
             paragraphs: ["얇은 베이스 레이어, 보온용 미드 레이어, 바람을 막는 겉옷. 세 겹이면 초겨울 산행은 충분하다.",
                          "땀이 식으면 금방 추워지니 면 소재는 피하자."]),
        Site(host: "jejustay.kr", brand: "제주숙소", color: "#AD1457",
             title: "바다 보이는 애월 숙소 후보 5곳", kicker: "여행 · 제주",
             image: "linear-gradient(170deg, #CFE3EC, #7FB3C8)",
             paragraphs: ["애월 해안도로를 따라 노을이 잘 보이는 숙소만 골랐다.", "체크인 전 짐 보관이 되는지 꼭 물어보자."]),
        Site(host: "flynote.kr", brand: "항공권 노트", color: "#1565C0",
             title: "제주행 항공권 가격 비교", kicker: "여행 · 항공",
             image: "linear-gradient(170deg, #E3F2FD, #90CAF9)",
             paragraphs: ["평일 오전 출발이 주말보다 평균 30% 저렴했다.", "수하물 포함 여부를 꼭 비교하자."]),
        Site(host: "oneulnews.kr", brand: "오늘신문", color: "#C8102E",
             title: "첫눈 예보, 이번 주말 중부 지방", kicker: "날씨",
             image: "linear-gradient(170deg, #ECEFF1, #B0BEC5)",
             paragraphs: ["기상청은 이번 주말 중부 내륙에 첫눈이 내릴 가능성이 있다고 밝혔다.", "출근길 빙판에 주의해야 한다."]),
    ]

    static func html(_ site: Site) -> String {
        let body = site.paragraphs.map { "<p>\($0)</p>" }.joined()
        // 광고 배너는 요소 숨기기 화면에서만 (차단 브라우저의 대표 화면에 광고가 보이지 않게).
        let showsAd = site.hasAd && (DebugLaunch.screen?.hasPrefix("picker") ?? false)
        let mountains = site.hasAd ? """
        <div style="position:absolute;left:-30px;right:-30px;bottom:0;height:150px;background:#7C9A82;clip-path:polygon(0 100%,0 60%,18% 30%,30% 48%,48% 8%,62% 40%,74% 26%,100% 64%,100% 100%)"></div>
        <div style="position:absolute;left:-30px;right:-30px;bottom:0;height:90px;background:#C9783E;clip-path:polygon(0 100%,0 40%,22% 70%,40% 30%,58% 62%,80% 20%,100% 50%,100% 100%)"></div>
        <div style="position:absolute;left:-30px;right:-30px;bottom:0;height:46px;background:#8E4B2A;clip-path:polygon(0 100%,0 50%,30% 20%,55% 60%,78% 30%,100% 55%,100% 100%)"></div>
        <div style="position:absolute;top:34px;right:64px;width:36px;height:36px;border-radius:18px;background:#F4E3B5"></div>
        """ : ""
        let ad = showsAd ? """
        <div class="ad"><span class="b">SALE</span><div><b>겨울 등산화 최대 70%</b><small>광고 · 장비몰</small></div></div>
        """ : ""
        return """
        <!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="color-scheme" content="light dark">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(site.title) - \(site.brand)</title>
        <style>
        body{margin:0;font-family:-apple-system,'Apple SD Gothic Neo',sans-serif;color:#1C1C1E;background:#fff}
        header{display:flex;justify-content:space-between;align-items:center;height:48px;padding:0 20px;border-bottom:1px solid #EFEFEF}
        header b{font-size:17px;font-weight:800;letter-spacing:-.6px;color:\(site.color)}
        header span{font-size:14px;color:#555;display:flex;gap:18px}
        .ad{display:flex;align-items:center;gap:12px;margin:18px 20px 0;height:96px;padding:0 16px;border-radius:8px;background:linear-gradient(120deg,#FFE3C2,#FFC98F)}
        .ad .b{width:56px;height:56px;border-radius:12px;background:#F27C22;color:#fff;font-weight:800;display:flex;align-items:center;justify-content:center}
        .ad b{display:block;font-size:15px;color:#7A3A06}.ad small{font-size:12px;color:#9A5A26}
        .k{display:block;margin:22px 20px 8px;font-size:13px;font-weight:600;color:\(site.color)}
        h1{margin:0 20px;font-size:26px;line-height:1.3;letter-spacing:-.8px}
        .m{display:block;margin:10px 20px 16px;font-size:13px;color:#8A8A8E}
        .img{position:relative;overflow:hidden;height:230px;margin:0 20px;border-radius:6px;background:\(site.hasAd ? "#DCE8EE" : site.image)}
        p{margin:16px 20px;font-size:16px;line-height:1.7}
        @media (prefers-color-scheme: dark){
          html,body{background:#111014;color:#ECEAF0} header{border-color:#26232C} header span{color:#A9A4B3}
          .m{color:#8C8796} header b,.k{filter:brightness(1.6)}
        }
        </style></head><body>
        <header><b>\(site.brand)</b><span><span>코스</span><span>장비</span><span>후기</span></span></header>
        \(ad)
        <span class="k">\(site.kicker)</span><h1>\(site.title)</h1><span class="m">글 김하늘 · 11월 21일 · 6분 읽기</span>
        <div class="img">\(mountains)</div>\(body)\(body)
        </body></html>
        """
    }

    /// 스토어 스크린샷은 가상 사이트(sites)를 쓴다(2026-12-03 사용자: 광고 차단 화면에 우리 브랜드 사이트가 나오면 애매함).
    /// 두잇랩·아키도 실제 페이지는 -realSites일 때만. (-fakeSites는 예전 옵션, 이제 기본값과 같다.)
    static var usesRealSites: Bool { ProcessInfo.processInfo.arguments.contains("-realSites") }

    struct Real {
        let url: String
        let title: String
    }

    static let real: [Real] = [
        Real(url: "https://archido.app/", title: "Archido"),
        Real(url: "https://doitlab.dev/", title: "두잇랩"),
        Real(url: "https://doitlab.dev/products/tiptoe/", title: "Tiptoe"),
        Real(url: "https://doitlab.dev/products/archido/", title: "Archido 소개"),
        Real(url: "https://doitlab.dev/products/luah/", title: "Luah"),
        Real(url: "https://doitlab.dev/products/mymon/", title: "Mymon"),
        Real(url: "https://doitlab.dev/products/grusoop/", title: "Grusoop"),
    ]

    static func load(_ site: Site, in tab: BrowserTab) {
        tab.webView.loadHTMLString(html(site), baseURL: URL(string: "https://\(site.host)/"))
    }

    static func load(real index: Int, in tab: BrowserTab) {
        tab.load(URL(string: real[index].url)!)
    }

    /// 선택된 탭에 첫 사이트를 띄운다.
    static func loadMain(store: TabStore, index: Int = 0) {
        guard let tab = store.selectedTab else { return }
        if usesRealSites { load(real: index, in: tab) } else { load(sites[0], in: tab) }
    }

    /// 탭 화면용: 그룹 두 개 + 그룹 없는 탭.
    static func seedTabs(store: TabStore) async {
        let first = store.selectedTab
        var tabs: [BrowserTab] = []
        if usesRealSites {
            let doitlab = store.addGroup(name: "두잇랩")
            let archido = store.addGroup(name: "아키도")
            if let first {
                _ = store.moveTab(id: first.id, toGroup: archido.id)
                load(real: 0, in: first)
            }
            for (index, group) in [(3, archido.id), (1, doitlab.id), (2, doitlab.id), (4, doitlab.id), (5, nil as UUID?)] {
                let tab = store.newTab(groupID: group, select: false)
                load(real: index, in: tab)
                tabs.append(tab)
            }
        } else {
            let climb = store.addGroup(name: "북한산 산행")
            let trip = store.addGroup(name: "제주 여행")
            if let first {
                _ = store.moveTab(id: first.id, toGroup: climb.id)
                load(sites[0], in: first)
            }
            for (index, group) in [(1, climb.id), (2, climb.id), (3, trip.id), (4, trip.id), (5, nil as UUID?)] {
                let tab = store.newTab(groupID: group, select: false)
                load(sites[index], in: tab)
                tabs.append(tab)
            }
        }
        // 카드 미리보기는 화면에 붙은 웹뷰에서만 찍힌다: 한 번씩 선택해 찍는다.
        for tab in tabs {
            store.select(tab)
            try? await Task.sleep(for: .seconds(2.5))
            await tab.captureSnapshot()
        }
        if let first {
            store.select(first)
            try? await Task.sleep(for: .seconds(1.5))
            await first.captureSnapshot()
        }
    }

    /// 새 탭 페이지용 즐겨찾기·최근 방문·보호 현황.
    static func seedLibrary() {
        guard let library = LibraryStore.shared, library.bookmarks.isEmpty else { return }
        if usesRealSites {
            for site in real where site.title != "Archido 소개" {
                _ = library.addBookmark(title: site.title, url: URL(string: site.url)!, isFavorite: true)
            }
            for site in [real[1], real[2], real[0]] {
                library.recordVisit(url: URL(string: site.url)!, title: site.title)
            }
        } else {
            for site in sites {
                _ = library.addBookmark(title: site.brand, url: URL(string: "https://\(site.host)/")!, isFavorite: true)
            }
            for site in sites.prefix(3).reversed() {
                library.recordVisit(url: URL(string: "https://\(site.host)/")!, title: site.title)
            }
        }
        // 새 탭 '바로가기'는 즐겨찾기와 따로라(12/1) 직접 넣는다.
        if usesRealSites {
            for site in real where site.title != "Archido 소개" { library.addShortcut(title: site.title, url: URL(string: site.url)!) }
        } else {
            for site in sites { library.addShortcut(title: site.brand, url: URL(string: "https://\(site.host)/")!) }
        }
        // 02 스크린샷 문구("이번 주에도 1,353개를 막았어요")와 맞춘다.
        if ProtectionStats.shared.weekTotal < 1353 { ProtectionStats.shared.record(1353 - ProtectionStats.shared.weekTotal) }
    }
}
#endif
