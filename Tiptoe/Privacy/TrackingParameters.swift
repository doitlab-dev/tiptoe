import Foundation

/// 주소에서 추적용 쿼리 파라미터를 지운다.
enum TrackingParameters {
    /// 어느 사이트에서든 지우는 이름.
    private static let global: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid",
        "li_fat_id", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking",
        "mkt_tok", "igshid", "wickedid", "vero_conv", "vero_id", "_openstat", "rb_clickid", "s_cid",
        "ncid", "srsltid", "_ga", "_gl", "epik", "sc_cid", "ef_id", "cvid", "oicd",
        // 12/10 보안 리포트 M2 보강
        "gad_source", "gad_campaignid", "_gcl_au", "fb_action_ids", "fb_action_types", "fb_source", "fb_ref",
        "igsh", "spm", "scm", "_bta_tid", "_bta_c", "trk_contact", "trk_msg", "trk_module", "trk_sid",
    ]

    /// 이 접두어로 시작하는 이름은 모두 지운다.
    private static let prefixes = ["utm_", "oly_", "pk_", "mtm_", "piwik_", "matomo_", "hsa_", "_gac_"]

    /// 특정 사이트에서만 추적에 쓰이는 이름 (호스트 끝부분 → 이름들).
    private static let perSite: [String: Set<String>] = [
        "youtube.com": ["si", "feature", "pp"],
        "youtu.be": ["si", "feature"],
        "spotify.com": ["si", "context"],
        "instagram.com": ["igsh", "igshid"],  // img_index는 슬라이드 번호라 남긴다
        "threads.net": ["igshid", "xmt"],
        "x.com": ["s", "t", "ref_src", "ref_url"],
        "twitter.com": ["s", "t", "ref_src", "ref_url"],
        "facebook.com": ["mibextid", "rdid", "share_url"],
        "tiktok.com": ["_r", "_t", "is_from_webapp", "sender_device", "is_copy_url"],
        "linkedin.com": ["trk", "trackingId", "lipi", "refId"],
        "amazon.com": ["pd_rd_r", "pd_rd_w", "pd_rd_wg", "pf_rd_p", "pf_rd_r", "pd_rd_i", "content-id", "psc", "ref_",
                       "tag", "linkCode", "camp", "creative", "creativeASIN", "linkId"],
        "coupang.com": ["traceid", "traceId", "itemsCount", "searchId", "sourceType", "clickEventId"],
    ]

    /// 지울 게 있으면 정리한 주소, 없으면 nil.
    static func clean(_ url: URL) -> URL? {
        // 인코딩된 그대로 다룬다(디코딩했다 다시 넣으면 %2B가 +로 바뀌어 공백으로 읽히는 등 값이 깨졌다, 12/8 리뷰).
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems, !items.isEmpty else { return cleanFragment(url) }
        let host = (url.host() ?? "").lowercased()
        let siteNames = perSite.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value ?? []

        let kept = items.filter { item in
            let name = item.name
            let lower = name.lowercased()
            if global.contains(lower) || siteNames.contains(name) || siteNames.contains(lower) { return false }
            return !prefixes.contains { lower.hasPrefix($0) }
        }
        guard kept.count != items.count else { return cleanFragment(url) }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        guard let cleaned = components.url else { return nil }
        return cleanFragment(cleaned) ?? cleaned
    }

    /// `#utm_source=…&fbclid=…`처럼 # 뒤에 쿼리 모양으로 붙은 추적 값도 지운다(M2). 앵커(#section)는 그대로.
    private static func cleanFragment(_ url: URL) -> URL? {
        guard let fragment = url.fragment(percentEncoded: true), fragment.contains("="),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let pairs = fragment.split(separator: "&", omittingEmptySubsequences: false).map(String.init)
        let kept = pairs.filter { pair in
            let name = String(pair.split(separator: "=", maxSplits: 1).first ?? "").lowercased()
            return !(global.contains(name) || prefixes.contains { name.hasPrefix($0) })
        }
        guard kept.count != pairs.count else { return nil }
        components.percentEncodedFragment = kept.isEmpty ? nil : kept.joined(separator: "&")
        return components.url
    }

    /// 밖으로 내보낼 주소(공유·복사·주소 편집). 페이지가 이동한 뒤 스크립트로 추적 파라미터를 다시 붙이는 사이트가 있어
    /// (유튜브 si, 쿠팡 등) 이동할 때만 지워서는 공유 링크에 남는다. 설정이 꺼져 있으면 그대로.
    static func shareable(_ url: URL) -> URL {
        guard SettingsKey.bool(SettingsKey.stripTrackingParameters) else { return url }
        // 이동할 때처럼 추적용 중간 주소·AMP 주소도 원래 주소로 바꾼 뒤 지운다.
        var result = url
        if let inner = LinkUnwrapper.unwrap(result) { result = inner }
        if let original = LinkUnwrapper.deAMP(result) { result = original }
        return clean(result) ?? result
    }
}
