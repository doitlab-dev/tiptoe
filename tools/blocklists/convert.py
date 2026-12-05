#!/usr/bin/env python3
"""
Adblock Plus 형식 필터 목록 → WebKit 콘텐츠 차단 규칙(WKContentRuleList JSON) 변환기.

GPL 변환 라이브러리를 쓰지 않으려고 직접 만든 최소 구현이다. 자주 쓰이는 문법만 지원하고,
모르는 문법은 안전하게 건너뛴다(잘못된 규칙 하나가 목록 전체 컴파일을 깨뜨리기 때문).

사용법:
  python3 -I convert.py --out <출력 폴더> \
      --list ads=<easylist.txt> --list privacy=<easyprivacy.txt> --list cookies=<cookie.txt>

출력:
  <이름>.json            WKContentRuleList 규칙 배열
  blocked-hosts.txt      막은 수를 셀 때 쓰는 도메인 목록 (||domain^ 형태의 무조건 차단만)
  metadata.json          목록 버전·규칙 수
"""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

MAX_RULES_PER_LIST = 140_000
CSS_BATCH = 200

RESOURCE_TYPES = {
    "script": "script",
    "image": "image",
    "stylesheet": "style-sheet",
    "css": "style-sheet",
    "font": "font",
    "media": "media",
    "xmlhttprequest": "raw",
    "xhr": "raw",
    "subdocument": "document",
    "frame": "document",
    "ping": "ping",
    "websocket": "websocket",
    "popup": "popup",
    "other": "other",
}
IGNORED_OPTIONS = {"important", "~important"}
REGEX_SPECIAL = set(".+?()[]{}$\\|/")
SEPARATOR = "[^-_.%a-z0-9]"
UNSUPPORTED_SELECTOR = re.compile(
    r":(has-text|-abp-contains|-abp-properties|xpath|matches-css|matches-attr|matches-path|upward|remove|style|contains|"
    r"min-text-length|watch-attr|others|if|if-not|nth-ancestor|properties|matches-property)\b|\[-ext-"
)


def to_url_filter(pattern):
    """ABP 패턴을 WebKit url-filter 정규식으로. 지원 못 하면 None."""
    if not pattern.isascii() or (pattern.startswith("/") and pattern.endswith("/") and len(pattern) > 1):
        return None
    prefix, suffix = "", ""
    if pattern.startswith("||"):
        prefix, pattern = r"^[^:]+://+([^:/]+\.)?", pattern[2:]
    elif pattern.startswith("|"):
        prefix, pattern = "^", pattern[1:]
    if pattern.endswith("|"):
        suffix, pattern = "$", pattern[:-1]
    if not pattern or "|" in pattern:
        return None

    out = []
    for i, ch in enumerate(pattern):
        if ch == "*":
            out.append(".*")
        elif ch == "^":
            # 끝의 ^도 구분 문자 하나로만 바꾼다. "(구분.*)?$"처럼 URL 끝까지 허용하는 꼴은 WebKit 컴파일을
            # 13배 느리게 만든다(4.8만 규칙 17.7초 → 1.3초). 도메인 뒤에는 항상 / 나 : 가 오므로 결과는 같다.
            # (경로 패턴이 URL 맨 끝에서 끝나는 드문 경우만 놓친다.)
            out.append(SEPARATOR)
        elif ch in REGEX_SPECIAL:
            out.append("\\" + ch)
        else:
            out.append(ch)
    body = "".join(out)
    # 접두 고정이 없으면 너무 넓게 걸리는 짧은 패턴은 버린다.
    if not prefix and len(pattern.replace("*", "")) < 5:
        return None
    result = prefix + body + suffix
    if result in (".*", "^.*"):
        return None
    return result


def parse_domains(value):
    include, exclude = [], []
    for d in value.split("|"):
        d = d.strip().lower()
        if not d or not d.replace("~", "").isascii() or "*" in d or "/" in d:
            continue
        (exclude if d.startswith("~") else include).append("*" + d.lstrip("~"))
    return include, exclude


def split_options(line):
    if "$" not in line:
        return line, []
    pattern, _, opts = line.rpartition("$")
    if not pattern or not re.fullmatch(r"[\w~=|.,*-]+", opts):
        return line, []
    return pattern, [o.strip().lower() for o in opts.split(",") if o.strip()]


def plain_host(pattern):
    """'||example.com^' → 'example.com' (경로·와일드카드 없는 도메인 차단만)."""
    m = re.fullmatch(r"\|\|([a-z0-9.-]+\.[a-z]{2,})\^?", pattern.lower())
    return m.group(1) if m else None


def convert_network(line, is_exception, hosts):
    pattern, options = split_options(line)
    trigger, types, negated = {}, [], []
    include, exclude = [], []
    page_scope = None  # 페이지 단위 예외: "document" / "elemhide" / "generichide"
    for opt in options:
        if opt in IGNORED_OPTIONS:
            continue
        if opt in ("third-party", "3p"):
            trigger["load-type"] = ["third-party"]
        elif opt in ("~third-party", "first-party", "1p"):
            trigger["load-type"] = ["first-party"]
        elif opt.startswith("domain="):
            include, exclude = parse_domains(opt[7:])
        elif opt == "match-case":
            trigger["url-filter-is-case-sensitive"] = True
        elif opt in RESOURCE_TYPES:
            types.append(RESOURCE_TYPES[opt])
        elif opt.startswith("~") and opt[1:] in RESOURCE_TYPES:
            negated.append(RESOURCE_TYPES[opt[1:]])
        elif opt == "~object":
            continue  # 플러그인 객체는 WebKit에 없음: 제외할 것이 없다
        elif is_exception and opt == "document":
            page_scope = "document"
        elif is_exception and opt in ("elemhide", "ehide"):
            page_scope = page_scope or "elemhide"
        elif is_exception and opt in ("generichide", "ghide"):
            page_scope = page_scope or "generichide"
        else:
            return None  # 모르는 옵션(redirect, csp, removeparam 등)은 건너뜀

    if page_scope:
        host = plain_host(pattern)
        if not host:
            return None
        # document는 그 사이트의 모든 차단을 끄고, elemhide/generichide는 요소 숨김만 끈다(네트워크 차단은 유지).
        # 어떤 규칙까지 끌지는 convert_list가 이 규칙을 넣는 위치로 정한다.
        return {"trigger": {"url-filter": ".*", "if-domain": ["*" + host]}, "action": {"type": "ignore-previous-rules"},
                "_scope": page_scope}

    if negated and not types:
        # ~script 같은 제외형: 나머지 종류 전부로 바꾼다.
        types = [t for t in set(RESOURCE_TYPES.values()) if t not in negated and t != "popup"]

    url_filter = to_url_filter(pattern)
    if not url_filter:
        return None
    trigger = {"url-filter": url_filter, **trigger}
    if types:
        trigger["resource-type"] = sorted(set(types))
    if include:
        trigger["if-domain"] = include
    elif exclude:
        trigger["unless-domain"] = exclude

    if not is_exception and hosts is not None and not options:
        host = plain_host(pattern)
        if host:
            hosts.add(host)
    return {"trigger": trigger, "action": {"type": "ignore-previous-rules" if is_exception else "block"}}


def convert_list(path, hosts):
    generic_css, domain_css, css_exceptions = [], {}, {}
    blocks, exceptions, page_exceptions = [], [], {}
    skipped = 0
    version = ""

    for raw in Path(path).read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("["):
            continue
        if line.startswith("!"):
            m = re.match(r"!\s*Version:\s*(\S+)", line)
            if m:
                version = m.group(1)
            continue

        if "#@#" in line:
            # 예외는 적힌 사이트에서만 그 선택자를 풀어 준다. 사이트가 없으면 어디서나.
            domains, selector = line.split("#@#", 1)
            inc, _ = parse_domains(domains.replace(",", "|"))
            css_exceptions.setdefault(selector, set()).update(inc or ["*"])
            continue
        # 확장 CSS(#?#) 중 :has()만 쓰는 규칙은 WebKit이 직접 지원하므로 일반 요소 숨김으로 바꾼다(iOS 16.4+).
        if "#?#" in line and "#@?#" not in line:
            line = line.replace("#?#", "##", 1).replace(":-abp-has(", ":has(")
        if any(t in line for t in ("#?#", "#$#", "#%#", "##+js", "##^", "$$", "#@$#", "#@?#")):
            skipped += 1
            continue
        if "##" in line:
            domains, selector = line.split("##", 1)
            selector = selector.replace(":-abp-has(", ":has(")
            if not selector or not selector.isascii() or UNSUPPORTED_SELECTOR.search(selector):
                skipped += 1
                continue
            if domains:
                inc, exc = parse_domains(domains.replace(",", "|"))
                if inc:
                    domain_css.setdefault(tuple(sorted(inc)), []).append(selector)
                elif exc:
                    # ~site##선택자: 그 사이트만 빼고 어디서나 숨김
                    generic_css.append((selector, tuple(sorted(exc))))
                else:
                    skipped += 1
                continue
            generic_css.append((selector, ()))
            continue

        is_exception = line.startswith("@@")
        rule = convert_network(line[2:] if is_exception else line, is_exception, hosts)
        if rule is None:
            skipped += 1
        elif "_scope" in rule:
            page_exceptions.setdefault(rule.pop("_scope"), []).append(rule)
        else:
            (exceptions if is_exception else blocks).append(rule)

    # 일반 요소 숨김: 예외 사이트 묶음이 같은 선택자끼리 모아 unless-domain으로 넣는다.
    by_unless = {}
    for selector, unless in dict.fromkeys(generic_css):
        exc = css_exceptions.get(selector, set())
        if "*" in exc:
            continue  # 어디서나 풀린 선택자
        key = tuple(sorted(set(unless) | exc))
        by_unless.setdefault(key, []).append(selector)

    # 순서가 곧 적용 범위다: ignore-previous-rules는 자기보다 앞에 있는 규칙만 무효로 한다.
    #   일반 요소 숨김 → generichide → 사이트별 요소 숨김 → elemhide → 네트워크 차단 → 예외(@@, document)
    rules = []
    for unless, selectors in by_unless.items():
        selectors = list(dict.fromkeys(selectors))
        for i in range(0, len(selectors), CSS_BATCH):
            trigger = {"url-filter": ".*"}
            if unless:
                trigger["unless-domain"] = list(unless)
            rules.append({"trigger": trigger,
                          "action": {"type": "css-display-none", "selector": ", ".join(selectors[i:i + CSS_BATCH])}})
    rules.extend(page_exceptions.get("generichide", []))
    for domains, selectors in domain_css.items():
        selectors = [s for s in dict.fromkeys(selectors)
                     if not (css_exceptions.get(s, set()) & (set(domains) | {"*"}))]
        for i in range(0, len(selectors), CSS_BATCH):
            rules.append({"trigger": {"url-filter": ".*", "if-domain": list(domains)},
                          "action": {"type": "css-display-none", "selector": ", ".join(selectors[i:i + CSS_BATCH])}})
    rules.extend(page_exceptions.get("elemhide", []))
    rules.extend(blocks)
    rules.extend(exceptions)
    rules.extend(page_exceptions.get("document", []))

    if len(rules) > MAX_RULES_PER_LIST:
        sys.exit(f"{path}: 규칙 {len(rules)}개 — 한도 {MAX_RULES_PER_LIST} 초과")
    return rules, {"version": version, "rules": len(rules), "skipped": skipped}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--list", action="append", required=True, help="name=path")
    args = parser.parse_args()

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    hosts = set()
    meta = {}
    for item in args.list:
        name, path = item.split("=", 1)
        # 여러 목록을 하나로 합칠 때: name=a.txt,b.txt (버전은 각 목록 버전을 +로 이어 붙인다)
        if "," in path:
            parts = path.split(",")
            versions = []
            merged = []
            for part in parts:
                text = Path(part).read_text(encoding="utf-8")
                found = next((l.split(":", 1)[1].strip() for l in text.splitlines()[:30] if l.startswith("! Version:")), "0")
                versions.append(found)
                merged.append("\n".join(l for l in text.splitlines() if not l.startswith("! Version:")))
            path = str(out / f".{name}-merged.txt")
            Path(path).write_text(f"! Version: {'+'.join(versions)}\n" + "\n".join(merged), encoding="utf-8")
        # 쿠키 배너 목록의 도메인은 '막은 수'에 넣지 않는다.
        rules, info = convert_list(path, hosts if name != "cookies" else None)
        text = json.dumps(rules, ensure_ascii=True, separators=(",", ":"))
        (out / f"{name}.json").write_text(text)
        # 앱이 컴파일 캐시 이름에 쓰는 내용 해시 (내용이 바뀌면 반드시 다시 컴파일되게)
        info["hash"] = hashlib.sha256(text.encode("utf-8")).hexdigest()[:16]
        meta[name] = info
        if path.endswith("-merged.txt"):
            Path(path).unlink()
        print(f"{name}: {info}")

    (out / "blocked-hosts.txt").write_text("\n".join(sorted(hosts)) + "\n")
    (out / "metadata.json").write_text(json.dumps(meta, indent=2, ensure_ascii=False) + "\n")
    print(f"blocked-hosts: {len(hosts)}")


if __name__ == "__main__":
    main()
