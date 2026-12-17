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

    /// 추적용 중간 주소·AMP 주소를 원래 주소로 바꾸고 추적 파라미터를 지운다(설정과 상관없이).
    /// 공유 확장("깨끗한 링크로")과 앱의 공유·복사가 함께 쓴다.
    static func fullyCleaned(_ url: URL) -> URL {
        var result = url
        // 중간 주소 안에 또 중간 주소가 든 경우(구글 → 페이스북 등)도 끝까지 푼다(12/17 리뷰). 되풀이 방지로 5번까지.
        for _ in 0..<5 { guard let inner = LinkUnwrapper.unwrap(result) else { break }; result = inner }
        if let original = LinkUnwrapper.deAMP(result) { result = original }
        return clean(result) ?? result
    }

    /// 발자국 미리보기: 링크에 붙은 추적 항목 이름(열기 전에 기기 안에서만 본다).
    /// 중간 주소("거쳐 가는 주소 example.com")·AMP 주소·지울 파라미터 이름 순. 없으면 빈 배열.
    static func footprint(of url: URL) -> [String] {
        var names: [String] = []
        var inner = url
        for _ in 0..<5 {
            guard let unwrapped = LinkUnwrapper.unwrap(inner) else { break }
            names.append("거쳐 가는 주소(\(inner.host() ?? "?"))")
            inner = unwrapped
        }
        if let original = LinkUnwrapper.deAMP(inner) { names.append("AMP 주소"); inner = original }
        guard let cleaned = clean(inner) else { return names }
        func items(_ url: URL) -> [String] {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems?.map(\.name) ?? []
            let fragment = url.fragment(percentEncoded: true).map { f in
                f.contains("=") ? f.split(separator: "&").map { String($0.split(separator: "=", maxSplits: 1).first ?? "") } : []
            } ?? []
            return query + fragment
        }
        var remaining = items(cleaned)
        for name in items(inner) {
            if let index = remaining.firstIndex(of: name) { remaining.remove(at: index) } else { names.append(name) }
        }
        return names
    }

    /// 지운 추적 항목 수(쿼리·# 뒤 값). 중간 주소를 푼 경우는 1개로 센다.
    static func removedCount(from original: URL, to cleaned: URL) -> Int {
        func count(_ url: URL) -> Int {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems?.count ?? 0
            let fragment = url.fragment(percentEncoded: true).map { $0.contains("=") ? $0.split(separator: "&").count : 0 } ?? 0
            return query + fragment
        }
        var inner = original
        var unwrapped = 0
        for _ in 0..<5 { guard let u = LinkUnwrapper.unwrap(inner) else { break }; inner = u; unwrapped = 1 }
        if let a = LinkUnwrapper.deAMP(inner) { inner = a; unwrapped += 1 }
        return unwrapped + max(0, count(inner) - count(cleaned))
    }
}
