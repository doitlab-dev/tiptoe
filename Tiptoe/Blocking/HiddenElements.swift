import Foundation
import Observation
import WebKit

/// 사용자가 직접 고른 "숨길 요소" (uBlock의 요소 숨기기와 같은 기능).
/// 사이트별 CSS 선택자를 기기에만 저장하고, ContentBlocker가 css-display-none 규칙으로 컴파일해 적용한다.
@MainActor
@Observable
final class HiddenElements {
    static let shared = HiddenElements()

    struct Rule: Codable, Hashable, Identifiable {
        var selector: String
        /// 목록에 보여 줄 짧은 설명 (예: "div · 320×250").
        var label: String
        var createdAt: Date
        var id: String { selector }
    }

    private static let storageKey = "hiddenElements.v1"
    /// 사이트(www. 뺀 호스트) → 규칙들.
    private(set) var rulesByHost: [String: [Rule]] = [:]
    /// 시크릿 탭에서 숨긴 것: 메모리에만 두고 차단 규칙으로 컴파일하지 않는다(디스크에 남지 않게).
    /// 시크릿 페이지를 열 때마다 스타일로 넣고, 마지막 시크릿 탭을 닫으면 지운다.
    private(set) var privateRulesByHost: [String: [Rule]] = [:]
    /// 규칙 목록 다시 컴파일은 한 번에 하나씩, 순서대로.
    private var rebuildTask: Task<Void, Never>?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: [Rule]].self, from: data) {
            rulesByHost = decoded
        }
    }

    static func siteKey(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    func rules(for host: String?, isPrivate: Bool = false) -> [Rule] {
        guard let host else { return [] }
        let key = Self.siteKey(host)
        return (rulesByHost[key] ?? []) + (isPrivate ? (privateRulesByHost[key] ?? []) : [])
    }

    /// 시크릿 탭에서만 숨긴 선택자들 (페이지에 스타일로 넣는다).
    func privateSelectors(for host: String?) -> [String] {
        guard let host else { return [] }
        return (privateRulesByHost[Self.siteKey(host)] ?? []).map(\.selector)
    }

    func clearPrivateSession() {
        privateRulesByHost = [:]
    }

    /// 진행 중인 규칙 다시 컴파일이 끝날 때까지 기다린다.
    func waitForRebuild() async {
        await rebuildTask?.value
    }

    var totalCount: Int { rulesByHost.values.reduce(0) { $0 + $1.count } }

    func add(_ selector: String, label: String, host: String, isPrivate: Bool = false) {
        let key = Self.siteKey(host)
        if isPrivate {
            var list = privateRulesByHost[key] ?? []
            guard !list.contains(where: { $0.selector == selector }) else { return }
            list.append(Rule(selector: selector, label: label, createdAt: Date()))
            privateRulesByHost[key] = list
            return
        }
        var list = rulesByHost[key] ?? []
        guard !list.contains(where: { $0.selector == selector }) else { return }
        list.append(Rule(selector: selector, label: label, createdAt: Date()))
        rulesByHost[key] = list
        changed(added: (key, selector))
    }

    /// 시크릿 탭에서 숨긴(이 세션에만 있는) 규칙인지.
    func isPrivateRule(_ rule: Rule, host: String) -> Bool {
        privateRulesByHost[Self.siteKey(host)]?.contains(where: { $0.selector == rule.selector }) == true
    }

    /// 시크릿 탭에서는 시크릿 세션에서 숨긴 것만 되돌린다(일반 탭에서 저장한 규칙은 건드리지 않음).
    func remove(_ rule: Rule, host: String, isPrivate: Bool = false) {
        let key = Self.siteKey(host)
        if isPrivate {
            privateRulesByHost[key]?.removeAll { $0.selector == rule.selector }
            return
        }
        rulesByHost[key]?.removeAll { $0.selector == rule.selector }
        if rulesByHost[key]?.isEmpty == true { rulesByHost[key] = nil }
        changed()
    }

    func removeAll(host: String, isPrivate: Bool = false) {
        if isPrivate {
            privateRulesByHost[Self.siteKey(host)] = nil
            return
        }
        guard rulesByHost[Self.siteKey(host)] != nil else { return }
        rulesByHost[Self.siteKey(host)] = nil
        changed()
    }

    func removeEverything() {
        rulesByHost = [:]
        changed()
    }

    /// WKContentRuleList JSON. 사이트마다 규칙 하나(선택자를 쉼표로 묶음). 비었으면 nil.
    func ruleListJSON() -> String? {
        let entries: [[String: Any]] = rulesByHost.keys.sorted().compactMap { host in
            guard let rules = rulesByHost[host], !rules.isEmpty else { return nil }
            return [
                "trigger": ["url-filter": ".*", "if-domain": ["*\(host)"]],
                "action": ["type": "css-display-none", "selector": rules.map(\.selector).joined(separator: ", ")],
            ]
        }
        guard !entries.isEmpty, let data = try? JSONSerialization.data(withJSONObject: entries) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// - Parameter added: 방금 추가한 규칙. WebKit이 이 규칙 때문에 목록 컴파일을 거부하면 되돌린다
    ///   (규칙 하나가 깨져 모든 사이트의 숨긴 요소가 멈추는 것 방지).
    private func save() {
        if let data = try? JSONEncoder().encode(rulesByHost) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private func changed(added: (host: String, selector: String)? = nil) {
        save()
        let previous = rebuildTask
        rebuildTask = Task {
            await previous?.value
            let ok = await ContentBlocker.shared.rebuildUserRules()
            if !ok, let added {
                rulesByHost[added.host]?.removeAll { $0.selector == added.selector }
                if rulesByHost[added.host]?.isEmpty == true { rulesByHost[added.host] = nil }
                save()
                await ContentBlocker.shared.rebuildUserRules()
            }
        }
    }
}

/// 페이지에서 숨길 영역을 고르는 모드. 페이지와 분리된 스크립트 공간(content world)에서 돌아
/// 사이트 스크립트가 끼어들거나 읽을 수 없다.
@MainActor
final class ElementPicker: NSObject, WKScriptMessageHandler {
    static let shared = ElementPicker()
    static let handlerName = "tiptoePicker"
    static let world = WKContentWorld.world(name: "TiptoePicker")

    struct Selection: Equatable {
        var count: Int
        var level: Int
        var label: String
    }

    private let tabs = NSMapTable<WKWebView, BrowserTab>.weakToWeakObjects()

    static func install(in controller: WKUserContentController) {
        controller.add(shared, contentWorld: world, name: handlerName)
    }

    func register(_ webView: WKWebView, tab: BrowserTab) {
        tabs.setObject(tab, forKey: webView)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = tabs.object(forKey: webView),
              let body = message.body as? [String: Any],
              let count = body["count"] as? Int, let level = body["level"] as? Int else { return }
        tab.pickerDidSelect(Selection(count: count, level: level, label: body["label"] as? String ?? ""))
    }

    // MARK: - 페이지 스크립트

    static let startScript = """
    if (window.__tpk) { return; }
    const accent = '#7A4CC2';
    const box = document.createElement('div');
    box.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;box-sizing:border-box;border:2px solid ' + accent + ';background:rgba(122,76,194,0.22);border-radius:6px;display:none;transition:top .12s,left .12s,width .12s,height .12s';
    const shield = document.createElement('div');
    shield.style.cssText = 'position:fixed;left:0;top:0;right:0;bottom:0;z-index:2147483646;background:rgba(0,0,0,0.04);cursor:crosshair';
    document.documentElement.appendChild(shield);
    document.documentElement.appendChild(box);
    const st = { chain: [], level: 0 };
    const usable = (s) => /^[A-Za-z_][\\w-]{1,48}$/.test(s) && !/\\d{4,}/.test(s);
    const unique = (sel, el) => { try { const m = document.querySelectorAll(sel); return m.length === 1 && m[0] === el; } catch (e) { return false; } };
    // 고른 요소 "하나만" 가리키는 선택자를 만든다. 반복되는 카드처럼 클래스가 같은 형제가 있으면 순번을 붙인다.
    const segment = (cur, withIndex) => {
      let part = CSS.escape(cur.localName);
      const cls = Array.from(cur.classList).filter(usable).slice(0, 3);
      if (cls.length) { part += '.' + cls.map((c) => CSS.escape(c)).join('.'); }
      const parent = cur.parentElement;
      if (parent && (withIndex || !cls.length)) {
        const same = Array.from(parent.children).filter((x) => x.localName === cur.localName);
        if (same.length > 1) { part += ':nth-of-type(' + (same.indexOf(cur) + 1) + ')'; }
      }
      return part;
    };
    const buildPath = (el, withIndex) => {
      const parts = [];
      for (let cur = el; cur && cur.nodeType === 1 && cur !== document.body && cur !== document.documentElement; cur = cur.parentElement) {
        parts.unshift(cur.id && usable(cur.id) ? '#' + CSS.escape(cur.id) : segment(cur, withIndex));
        const sel = parts.join(' > ');
        if (unique(sel, el)) { return sel; }
      }
      return null;
    };
    const selectorFor = (el) => {
      const short = buildPath(el, false) || buildPath(el, true);
      if (short) { return short; }
      // 마지막 방법: body부터 모든 단계에 순번을 붙인 경로 (항상 하나만 가리킴)
      const parts = [];
      for (let cur = el; cur && cur !== document.body && cur !== document.documentElement; cur = cur.parentElement) {
        const parent = cur.parentElement;
        const same = parent ? Array.from(parent.children).filter((x) => x.localName === cur.localName) : [cur];
        parts.unshift(CSS.escape(cur.localName) + ':nth-of-type(' + (same.indexOf(cur) + 1) + ')');
      }
      const full = 'body > ' + parts.join(' > ');
      return unique(full, el) ? full : null;
    };
    const current = () => st.chain[st.level];
    const draw = () => {
      const el = current();
      if (!el) { box.style.display = 'none'; return; }
      const r = el.getBoundingClientRect();
      box.style.display = 'block';
      box.style.left = r.left + 'px'; box.style.top = r.top + 'px';
      box.style.width = r.width + 'px'; box.style.height = r.height + 'px';
    };
    const label = (el) => {
      const r = el.getBoundingClientRect();
      return el.localName + ' · ' + Math.round(r.width) + '×' + Math.round(r.height);
    };
    const report = () => {
      const el = current();
      window.webkit.messageHandlers.\(handlerName).postMessage({ count: st.chain.length, level: st.level, label: el ? label(el) : '' });
    };
    const onTap = (e) => {
      e.preventDefault(); e.stopPropagation();
      shield.style.pointerEvents = 'none';
      const hit = document.elementFromPoint(e.clientX, e.clientY);
      shield.style.pointerEvents = 'auto';
      const chain = [];
      for (let n = hit; n && n !== document.body && n !== document.documentElement; n = n.parentElement) {
        if (n === box || n === shield) { continue; }
        const r = n.getBoundingClientRect();
        if (r.width < 2 || r.height < 2) { continue; }
        chain.push(n);
      }
      if (!chain.length) { return; }
      st.chain = chain; st.level = 0;
      draw(); report();
    };
    shield.addEventListener('click', onTap, true);
    window.addEventListener('scroll', draw, true);
    window.addEventListener('resize', draw);
    window.__tpk = {
      setLevel: (n) => { st.level = Math.max(0, Math.min(st.chain.length - 1, n)); draw(); report(); },
      selector: () => { const el = current(); return el ? selectorFor(el) : null; },
      label: () => { const el = current(); return el ? label(el) : ''; },
      stop: () => {
        shield.remove(); box.remove();
        window.removeEventListener('scroll', draw, true);
        window.removeEventListener('resize', draw);
        delete window.__tpk;
      },
    };
    """

    /// 고른 선택자를 지금 페이지에 바로 적용(규칙 목록은 다음 페이지 이동부터 반영되므로).
    static let hideNowScript = """
    let style = document.getElementById('tiptoe-hidden-elements');
    if (!style) {
      style = document.createElement('style');
      style.id = 'tiptoe-hidden-elements';
      (document.head || document.documentElement).appendChild(style);
    }
    style.textContent += selector + '{display:none !important}\\n';
    """
}
