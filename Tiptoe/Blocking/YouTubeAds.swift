import Foundation
import WebKit

/// 유튜브 영상 광고 막기.
///
/// 유튜브는 광고 정보를 플레이어 응답(JSON) 안에 담아 보내고, 광고 영상도 일반 영상과 같은 서버에서 온다.
/// 그래서 주소 차단(WKContentRuleList)으로는 첫 재생 광고를 못 막는다. 처음 연 페이지는 광고 정보가 HTML 안의
/// `ytInitialPlayerResponse`에 들어 있고, 다시 재생할 때만 따로 요청(`/player/ad_break` 등)해서 그쪽만 막혔다(12/5 사용자 보고).
///
/// uBlock Origin의 유튜브 규칙(`json-prune`, `set`)과 같은 방식: 플레이어가 읽기 전에 응답에서 광고 항목을 지운다.
/// 페이지 공간에서 돌아야 해서(페이지의 JSON.parse·fetch를 감싸야 함) 유튜브 프레임에서만 동작하게 스스로 확인한다.
/// 유튜브가 구조를 바꾸면 uBlock 필터(uBlockOrigin/uAssets `filters/filters.txt`·`quick-fixes.txt`의 youtube 항목)를 보고 키를 고친다.
@MainActor
enum YouTubeAds {
    /// 지울 키(데이터). 플레이어 응답 바로 아래에 있다. 원격 갱신(`RuleUpdater`)으로 받은 값이 있으면 그걸 쓴다.
    /// - adPlacements·playerAds·adSlots: 광고 일정과 광고 영상 정보
    /// - auxiliaryUi.messageRenderers 아래 bkaEnforcementMessageViewModel: "광고 차단기는 허용되지 않습니다" 안내
    static let defaultKeys = ["adPlacements", "playerAds", "adSlots"]
    static let defaultMessageKeys = ["bkaEnforcementMessageViewModel"]

    /// 스크립트 맨 앞 표시. 탭의 스크립트 목록에서 이 스크립트를 찾을 때 쓴다(키가 바뀌면 본문이 달라지므로).
    private static let marker = "/*tiptoe:youtube-ads*/"
    private static var cached: (keys: [String], messageKeys: [String], script: WKUserScript)?

    /// 지금 키로 만든 스크립트. 키는 JSON 문자열 배열로만 넣는다(받은 데이터가 코드로 실행되지 않게).
    static var script: WKUserScript {
        let keys = RuleUpdater.youTubeKeys ?? defaultKeys
        let messageKeys = RuleUpdater.youTubeMessageKeys ?? defaultMessageKeys
        if let cached, cached.keys == keys, cached.messageKeys == messageKeys { return cached.script }
        let keysJSON = jsonArray(keys)
        let messageKeysJSON = jsonArray(messageKeys)
        let made = WKUserScript(source: marker + """
    (() => {
      const h = location.hostname;
      if (!/(^|\\.)(youtube\\.com|youtube-nocookie\\.com)$/.test(h)) return;
      const KEYS = \(keysJSON);
      const MESSAGE_KEYS = \(messageKeysJSON);
      const MARKS = KEYS.map((k) => '"' + k + '"').concat(MESSAGE_KEYS, ['"adClientParams"', '"adSlotRenderer"']);
      // 쇼츠: 다음 영상 목록(reel_watch_sequence의 entries)에 광고가 영상처럼 끼워져 온다(12/14 사용자 보고).
      // uBlock의 `json-prune entries.[-].command.reelWatchEndpoint.adClientParams.isAd`와 같이 광고 항목만 뺀다.
      const isReelAd = (e) => {
        if (!e || typeof e !== 'object') return false;
        if (e.adSlotRenderer) return true;
        const p = e.command && e.command.reelWatchEndpoint && e.command.reelWatchEndpoint.adClientParams;
        return !!(p && p.isAd);
      };
      const pruneReels = (o) => {
        const r = o.response;
        const lists = [o, o.reelWatchSequenceResponse, r, r && r.reelWatchSequenceResponse].filter((x) => x && Array.isArray(x.entries));
        for (const l of lists) {
          if (l.entries.some(isReelAd)) l.entries = l.entries.filter((e) => !isReelAd(e));
        }
      };
      const clean = (o) => {
        if (!o || typeof o !== 'object') return false;
        let hit = false;
        for (const k of KEYS) if (k in o) { delete o[k]; hit = true; }
        const mr = o.auxiliaryUi && o.auxiliaryUi.messageRenderers;
        if (mr) for (const k of MESSAGE_KEYS) if (k in mr) { delete mr[k]; hit = true; }
        return hit;
      };
      // 플레이어 응답은 그대로, 또는 { playerResponse }·[{ playerResponse }] 안에 온다.
      const prune = (o, depth = 0) => {
        if (!o || typeof o !== 'object' || depth > 3) return o;
        if (Array.isArray(o)) { for (const x of o) prune(x, depth + 1); return o; }
        clean(o);
        pruneReels(o);
        if (o.playerResponse) clean(o.playerResponse);
        if (o.response && o.response.playerResponse) clean(o.response.playerResponse);
        return o;
      };

      // 1) 처음 연 페이지: HTML 안의 `var ytInitialPlayerResponse = {...}`는 JSON.parse를 거치지 않는다.
      //    접근자를 먼저 걸어 두면 대입할 때 지운다.
      let initial;
      try {
        Object.defineProperty(window, 'ytInitialPlayerResponse', {
          configurable: true,
          get: () => initial,
          set: (v) => { initial = prune(v); },
        });
      } catch (_) {}

      // 2) 페이지 안에서 다시 받은 응답: JSON.parse와 Response.json을 감싼다.
      //    Proxy로 감싸서 toString이 원래 함수처럼 보이게 한다(유튜브의 차단기 감지 대비).
      try {
        JSON.parse = new Proxy(JSON.parse, {
          apply(target, self, args) {
            const r = Reflect.apply(target, self, args);
            const s = args[0];
            if (typeof s === 'string' && s.length > 200 && MARKS.some((m) => s.includes(m))) prune(r);
            return r;
          },
        });
      } catch (_) {}
      try {
        const proto = Response.prototype;
        proto.json = new Proxy(proto.json, {
          apply(target, self, args) {
            return Reflect.apply(target, self, args).then((r) => prune(r));
          },
        });
      } catch (_) {}
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
        cached = (keys, messageKeys, made)
        return made
    }

    private static func jsonArray(_ values: [String]) -> String {
        let safe = values.filter { $0.range(of: "^[A-Za-z0-9_]{1,80}$", options: .regularExpression) != nil }
        let data = (try? JSONSerialization.data(withJSONObject: safe)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// 탭의 스크립트 목록에 넣거나 뺀다. WebKit은 스크립트 하나만 빼는 기능이 없어서 전부 지우고 다시 붙인다.
    /// 메인 프레임 이동 직전에 불러야 다음 문서부터 반영된다.
    static func sync(_ controller: WKUserContentController, enabled: Bool) {
        let current = controller.userScripts
        let wanted = script
        let isInstalled = current.contains { $0.source == wanted.source }
        let hasOld = current.contains { $0.source.hasPrefix(marker) && $0.source != wanted.source }
        guard isInstalled != enabled || hasOld else { return }
        let others = current.filter { !$0.source.hasPrefix(marker) }
        controller.removeAllUserScripts()
        if enabled { controller.addUserScript(wanted) }
        for s in others { controller.addUserScript(s) }
    }
}
