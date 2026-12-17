import AVKit
#if DEBUG
import Foundation
import UIKit
import WebKit

/// 개발용 실행 인자. 시뮬레이터에서 특정 화면을 바로 띄워 확인할 때 쓴다.
/// 예: `-screen tabs` `-screen cards` `-screen menu` `-screen site` `-screen settings`
///     `-screen address` `-screen newtab` `-screen private` `-screen appcard`
@MainActor
enum DebugLaunch {
    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-screen"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// `-open <url>`: 현재 탭에서 주소를 연다(메모리 저장소).
    static var openURL: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-open"), index + 1 < args.count else { return nil }
        return URL(string: args[index + 1])
    }

    /// 실제 저장 탭을 건드리지 않아야 하는 데모 실행인지.
    static var usesMemoryStore: Bool { screen != nil || openURL != nil || DemoSites.isEnabled }

    /// 앱 루트에서 한 번 실행: 데모 탭을 채우고 필요한 화면을 연다.
    /// `-seedDemo`: 실제 저장소에 데모 탭을 채운다. `-openTabs`: 실제 저장소 상태로 탭 화면을 연다.
    static func run(store: TabStore, showTabs: () -> Void) async {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-seedDemo") { store.seedDemo() }
        // `-protectionOff a.com,b.com` / `-protectionOn a.com,b.com`: 이 사이트들의 보호를 끄거나 켠 채로 시작(사이트 시트와 같음).
        // 시뮬레이터 설정 캐시 때문에 defaults로 넣으면 안 먹는다.
        for (flag, on) in [("-protectionOff", false), ("-protectionOn", true)] {
            if let index = args.firstIndex(of: flag), index + 1 < args.count {
                for host in args[index + 1].split(separator: ",") { SiteSettings.shared.setProtection(on, for: String(host)) }
            }
        }
        if args.contains("-eraseTest") {
            // 흔적 지우기: 네이버는 지키고 다음은 지운다 → 남은 사이트 데이터·탭 수 확인
            SiteSettings.shared.setKeptOnErase(true, for: "m.naver.com")
            _ = store.newTab(url: URL(string: "https://m.naver.com")!)
            _ = store.newTab(url: URL(string: "https://m.daum.net")!)
            try? await Task.sleep(for: .seconds(10))
            let before = await WKWebsiteDataStore.default().dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).map(\.displayName).sorted()
            NSLog("[EraseTest] before tabs=%d data=%@", store.tabs.count, before.joined(separator: ","))
            if let library = LibraryStore.shared { await TrailEraser.erase(.everything, tabs: store, library: library) }
            let after = await WKWebsiteDataStore.default().dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).map(\.displayName).sorted()
            NSLog("[EraseTest] after tabs=%d data=%@", store.tabs.count, after.joined(separator: ","))
            SiteSettings.shared.setKeptOnErase(false, for: "m.naver.com")
        }
        // `-evalFile <경로>`: 그 파일(자바스크립트, 페이지 공간, await 가능)이 바뀔 때마다 지금 탭에서 실행하고 결과를 로그로.
        // 앱을 다시 빌드하지 않고 사이트 동작을 단계별로 따라가 볼 때 쓴다(티웨이 검색 등).
        if let index = args.firstIndex(of: "-evalFile"), index + 1 < args.count {
            let path = args[index + 1]
            Task {
                var lastStamp: Date?
                while true {
                    try? await Task.sleep(for: .seconds(1))
                    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                          let stamp = attrs[.modificationDate] as? Date, stamp != lastStamp,
                          let source = try? String(contentsOfFile: path, encoding: .utf8),
                          let tab = store.selectedTab else { continue }
                    lastStamp = stamp
                    do {
                        let result = try await tab.webView.callAsyncJavaScript(source, contentWorld: .page)
                        NSLog("[Eval] %@ => %@", tab.url?.absoluteString ?? "-", String(describing: result ?? "nil"))
                    } catch {
                        NSLog("[Eval] error: %@", String(describing: error))
                    }
                }
            }
        }
        if args.contains("-blankTest"), let tab = store.selectedTab {
            // target=_blank 링크(추적 파라미터 포함)가 새 탭으로 열리는지, SPA 주소 변경이 반영되는지 시험
            await ContentBlocker.shared.prepare()
            tab.webView.loadHTMLString("<meta name=viewport content='width=device-width'><a id=l target=_blank href='https://example.com/?utm_source=test&id=1'>open</a>",
                                       baseURL: URL(string: "https://blank.test/"))
            try? await Task.sleep(for: .seconds(3))
            _ = try? await tab.webView.callAsyncJavaScript("history.pushState({}, '', '/spa-page')", contentWorld: .page)
            try? await Task.sleep(for: .seconds(1))
            NSLog("[BlankTest] after pushState: %@", tab.url?.absoluteString ?? "-")
            _ = try? await tab.webView.callAsyncJavaScript("document.getElementById('l').click()", contentWorld: .page)
            try? await Task.sleep(for: .seconds(5))
            NSLog("[BlankTest] tabs: %@", store.tabs.map { $0.url?.absoluteString ?? "nil" }.joined(separator: " | "))
            NSLog("[BlankTest] selected: %@", store.selectedTab?.url?.absoluteString ?? "-")
        }
        if args.contains("-downloadNameTest"), let tab = store.selectedTab {
            // Gmail 첨부파일 흉내: 서버는 filename="??? ??.pdf"를 보내고, 화면에는 한글 이름이 적혀 있다.
            await ContentBlocker.shared.prepare()
            let href = "https://httpbin.org/response-headers?Content-Type=application/pdf&Content-Disposition=attachment;%20filename=%22%3F%3F%3F%20%3F%3F.pdf%22"
            tab.webView.loadHTMLString("""
            <meta name=viewport content='width=device-width'>
            <div class=chip><span>큐레이븐 딥링크 정책·작업 구분.pdf</span><span>120 KB</span>
            <div role=button aria-label='다운로드' id=b>⬇</div></div>
            <script>document.getElementById('b').onclick=()=>{location.href='\(href)'};
            setTimeout(()=>document.getElementById('b').click(),2500)</script>
            """, baseURL: URL(string: "https://dl.test/"))
        }
        if args.contains("-barToggleTest"), let tab = store.selectedTab {
            // 주소창이 접히고 펼쳐질 때 웹페이지 크기·뷰포트가 바뀌는지 잰다(Gmail 스크롤 중 탭 문제).
            tab.webView.loadHTMLString("<meta name=viewport content='width=device-width'><div style='height:4000px;background:linear-gradient(#fff,#ccc)'>tall</div>",
                                       baseURL: URL(string: "https://bar.test/"))
            try? await Task.sleep(for: .seconds(2))
            // -fixedBottom: 하단 고정 메뉴가 있는 페이지처럼(웹페이지를 바 앞에서 끝냄)
            if args.contains("-fixedBottom") { tab.hasFixedBottomBar = true }
            for step in 0..<6 {
                tab.isBarCollapsed = step % 2 == 0
                try? await Task.sleep(for: .seconds(1.5))
                let wv = tab.webView
                let js = (try? await wv.evaluateJavaScript("innerWidth+'x'+innerHeight+' vv='+Math.round(visualViewport.height)")) as? String ?? "-"
                NSLog("[BarTest] collapsed=%@ frame=%@ safe=%@ inset=%@ adjusted=%@ js=%@", tab.isBarCollapsed ? "Y" : "N",
                      NSCoder.string(for: wv.frame), NSCoder.string(for: wv.safeAreaInsets),
                      NSCoder.string(for: wv.scrollView.contentInset), NSCoder.string(for: wv.scrollView.adjustedContentInset), js)
            }
        }
        if args.contains("-mediaTest") {
            await ContentBlocker.shared.prepare()
            store.selectedTab?.webView.loadHTMLString(
                "<meta name=viewport content='width=device-width'><video id=v src='https://www.w3schools.com/html/mov_bbb.mp4' autoplay loop playsinline controls style='width:100%'></video>",
                baseURL: URL(string: "https://media.test/"))
            Task {
                if args.contains("-pip"), let tab = store.selectedTab {
                    try? await Task.sleep(for: .seconds(6))
                    NSLog("[PiP] AVKit supported: %@", AVPictureInPictureController.isPictureInPictureSupported() ? "yes" : "no")
                    let probe = try? await tab.webView.callAsyncJavaScript("const v = document.querySelector('video'); return [typeof v.webkitSupportsPresentationMode, v.webkitSupportsPresentationMode ? v.webkitSupportsPresentationMode('picture-in-picture') : null, document.pictureInPictureEnabled, v.readyState]", contentWorld: .page)
                    NSLog("[PiP] probe: %@", String(describing: probe))
                    await BackgroundPlayback.shared.enterPictureInPicture(tab)
                    try? await Task.sleep(for: .seconds(2))
                    let mode = try? await tab.webView.callAsyncJavaScript("return document.querySelector('video').webkitPresentationMode", contentWorld: .page)
                    NSLog("[PiP] presentation mode: %@", String(describing: mode))
                }
                for second in 0..<40 {
                    try? await Task.sleep(for: .seconds(1))
                    if let tab = store.selectedTab {
                        let state = await tab.webView.requestMediaPlaybackState()
                        NSLog("[MediaTest] t=%d state=%d appState=%d", second, state.rawValue, UIApplication.shared.applicationState.rawValue)
                    }
                }
            }
        }
        if args.contains("-dialogTest") || args.contains("-downloadTest"), let tab = store.selectedTab {
            await ContentBlocker.shared.prepare()
            let body = args.contains("-dialogTest")
                ? "<script>setTimeout(() => { document.body.dataset.r = confirm('이 글을 삭제할까요?') }, 800)</script>"
                : "<a id=d download='메모.txt' href='data:text/plain;charset=utf-8,hello'>download</a><script>setTimeout(() => document.getElementById('d').click(), 800)</script>"
            tab.webView.loadHTMLString("<meta name=viewport content='width=device-width'>" + body, baseURL: URL(string: "https://feature.test/"))
        }
        if args.contains("-clearCache") {
            let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]
            await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
        }
        if let openURL {
            await ContentBlocker.shared.prepare()
            store.selectedTab?.load(openURL)
        }
        if args.contains("-zoomTest"), let tab = store.selectedTab {
            // 사이트별 확대: example.com 150% → example.org(100%) → example.com(150%)
            tab.load(URL(string: "https://example.com")!)
            try? await Task.sleep(for: .seconds(4))
            tab.pageZoom = 1.5
            tab.load(URL(string: "https://example.org")!)
            try? await Task.sleep(for: .seconds(4))
            let other = tab.pageZoom
            tab.load(URL(string: "https://example.com")!)
            try? await Task.sleep(for: .seconds(4))
            NSLog("[ZoomTest] other=%.2f back=%.2f webView=%.2f", other, tab.pageZoom, tab.webView.pageZoom)
            tab.pageZoom = 1.0
        }
        if let index = args.firstIndex(of: "-quickAction"), index + 1 < args.count {
            // 위젯·단축어 동작 흉내: newTab · private · qr · search:<검색어>
            try? await Task.sleep(for: .seconds(2))
            let value = args[index + 1]
            switch value {
            case "newTab": QuickActionInbox.post(.newTab)
            case "private": QuickActionInbox.post(.privateTab)
            case "qr": QuickActionInbox.post(.scanQR)
            default: if value.hasPrefix("search:") { QuickActionInbox.post(.search(String(value.dropFirst(7)))) }
            }
            try? await Task.sleep(for: .seconds(3))
            NSLog("[QuickAction] tabs=%d selected=%@ private=%@", store.tabs.count, store.selectedTab?.url?.absoluteString ?? "-",
                  store.selectedTab?.isPrivate == true ? "Y" : "N")
        }
        if args.contains("-isolationTest") {
            // 그룹별 로그인 격리: 격리 그룹 탭에서 쿠키를 심고, 일반 탭·그룹 밖으로 옮긴 탭에서 안 보이는지.
            try? await Task.sleep(for: .seconds(2))
            let group = store.addGroup(name: "격리 시험")
            store.setIsolation(group.id, true)
            let body = "document.body.innerText.replace(/\\s+/g, ' ')"
            func read(_ tab: BrowserTab) async -> String {
                (try? await tab.webView.evaluateJavaScript(body)) as? String ?? "-"
            }
            let isolated = store.newTab(url: URL(string: "https://httpbin.org/cookies/set?tiptoe=isolated")!, groupID: group.id)
            try? await Task.sleep(for: .seconds(5))
            NSLog("[Isolation] isolated tab store=%@ cookies=%@", isolated.activeStoreID?.uuidString ?? "default", await read(isolated))
            let normal = store.newTab(url: URL(string: "https://httpbin.org/cookies")!)
            try? await Task.sleep(for: .seconds(5))
            NSLog("[Isolation] normal tab cookies=%@", await read(normal))
            store.select(isolated)
            store.move(isolated, to: nil)
            let moved = store.tab(id: isolated.id)!
            moved.load(URL(string: "https://httpbin.org/cookies")!)
            try? await Task.sleep(for: .seconds(5))
            NSLog("[Isolation] moved out same=%@ store=%@ cookies=%@", moved === isolated ? "Y" : "N",
                  moved.activeStoreID?.uuidString ?? "default", await read(moved))
            store.deleteGroup(group.id)
        }
        if args.contains("-darkTest") {
            // 사이트별 다크 모드: 연 페이지(-open)에서 켜고, 다시 불러와도 유지되는지 본다. 끝나면 끈다.
            try? await Task.sleep(for: .seconds(5))
            guard let tab = store.selectedTab else { return }
            tab.setDarkMode(true)
            try? await Task.sleep(for: .seconds(2))
            NSLog("[DarkTest] on, pageColor=%@", String(describing: tab.pageColor))
            try? await Task.sleep(for: .seconds(4))
            tab.reload()
            try? await Task.sleep(for: .seconds(5))
            NSLog("[DarkTest] reloaded, pageColor=%@", String(describing: tab.pageColor))
            if args.contains("-darkOff") { tab.setDarkMode(false) }
        }
        if args.contains("-readerTest") {
            try? await Task.sleep(for: .seconds(6))
            let article = await store.selectedTab?.extractArticle()
            NSLog("[ReaderTest] title=%@ length=%d head=%@", article?.title ?? "nil", article?.contentHTML.count ?? -1, String(article?.contentHTML.prefix(1200) ?? ""))
        }
        if args.contains("-pdfTest") {
            // 페이지 PDF 저장: 다 불러온 뒤 저장하고 다운로드 폴더를 확인(-open이 탭을 새로 만들 수 있어 기다린 뒤에 고른다)
            try? await Task.sleep(for: .seconds(8))
            if let tab = store.selectedTab { DownloadManager.shared.savePagePDF(from: tab) }
            let files = (try? FileManager.default.contentsOfDirectory(at: DownloadManager.folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for file in files where file.pathExtension == "pdf" {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                NSLog("[PDFTest] %@ %d bytes", file.lastPathComponent, size)
            }
        }
        if args.contains("-hitTest") {
            // 화면 가운데·하단 바 위치를 누르면 어떤 뷰가 터치를 받는지 기록 (웹뷰까지 터치가 내려가는지 확인용)
            try? await Task.sleep(for: .seconds(8))
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            if let window {
                for point in [CGPoint(x: window.bounds.midX, y: window.bounds.midY),
                              CGPoint(x: window.bounds.midX, y: window.bounds.height - 60)] {
                    var view = window.hitTest(point, with: nil)
                    var chain: [String] = []
                    while let v = view, chain.count < 12 { chain.append(String(describing: type(of: v))); view = v.superview }
                    NSLog("[HitTest] %@ -> %@", NSCoder.string(for: point), chain.joined(separator: " < "))
                }
            }
        }
        if args.contains("-openTabs") {
            try? await Task.sleep(for: .seconds(4))
            showTabs()
        }
        if DemoSites.isEnabled {
            // 스토어 스크린샷: 가상 사이트로 채운다 (-demoSite [-screen cards|newtab|private|...]).
            await ContentBlocker.shared.prepare()
            DemoSites.seedLibrary()
            switch screen {
            case "tabs", "cards":
                UserDefaults.standard.set(screen == "cards" ? "card" : "list", forKey: SettingsKey.tabsLayout)
                await DemoSites.seedTabs(store: store)
                try? await Task.sleep(for: .seconds(1))
                showTabs()
            case "newtab":
                store.newTab()
            case "private":
                let tab = store.newTab(isPrivate: true)
                if DemoSites.usesRealSites { DemoSites.load(real: 3, in: tab) } else { DemoSites.load(DemoSites.sites[3], in: tab) }
            case "picker", "pickercommit":
                DemoSites.loadMain(store: store, index: 1)
            default:
                DemoSites.loadMain(store: store)
                if !DemoSites.usesRealSites {
                    // 보호 시트에 보일 막은 수 (가상 페이지라 실제로 막을 요청이 없다)
                    try? await Task.sleep(for: .seconds(2))
                    let demo = ["doubleclick.net", "googletagmanager.com", "criteo.com", "facebook.net", "adnxs.com", "taboola.com", "analytics.naver.com"]
                    for i in 0..<23 { store.selectedTab?.recordBlocked(host: demo[i % demo.count]) }
                }
            }
            return
        }
        guard let screen else { return }
        switch screen {
        case "tabs", "cards":
            UserDefaults.standard.set(screen == "cards" ? "card" : "list", forKey: SettingsKey.tabsLayout)
            store.seedDemo()
            try? await Task.sleep(for: .seconds(5))
            showTabs()
        case "newtab":
            LibraryStore.shared?.seedDemo()
            if ProtectionStats.shared.weekTotal == 0 { ProtectionStats.shared.record(214) }
            store.newTab()
        case "shortcuts", "addshortcut":
            // 새 탭 바로가기: 넣어 둔 아이콘(네이버·YouTube)과 직접 추가한 사이트(아이콘 받아 오기)
            for (title, url) in [("네이버", "https://www.naver.com"), ("YouTube", "https://www.youtube.com"), ("Swift", "https://www.swift.org")] {
                LibraryStore.shared?.addShortcut(title: title, url: URL(string: url)!)
            }
            store.newTab()
        case "library":
            LibraryStore.shared?.seedDemo()
        case "stale":
            store.seedDemo()
            for tab in store.tabs.dropFirst(2) { tab.lastActiveAt = Date().addingTimeInterval(-10 * 86_400) }
            try? await Task.sleep(for: .seconds(3))
            store.checkStaleTabs(force: true)
        case "blanktabs", "blankcards":
            UserDefaults.standard.set(screen == "blankcards" ? "card" : "list", forKey: SettingsKey.tabsLayout)
            store.newTab()
            store.newTab()
            try? await Task.sleep(for: .seconds(2))
            showTabs()
        case "privatethennormal":
            let normal = store.selectedTab
            store.newTab(isPrivate: true)
            try? await Task.sleep(for: .seconds(3))
            if let normal { store.select(normal) }
        case "darkthensystem":
            UserDefaults.standard.set(Appearance.dark.rawValue, forKey: SettingsKey.appearance)
            try? await Task.sleep(for: .seconds(3))
            UserDefaults.standard.set(Appearance.system.rawValue, forKey: SettingsKey.appearance)
        case "undo":
            store.seedDemo()
            try? await Task.sleep(for: .seconds(3))
            store.closeWithUndo(Array(store.tabs.suffix(2)))
        case "private":
            store.newTab(isPrivate: true)
        default:
            break
        }
    }
}
#endif
