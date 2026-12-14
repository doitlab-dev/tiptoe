#!/usr/bin/env python3
"""
원격 갱신용 차단 목록 묶음 만들기 (RuleUpdater가 받는 정적 파일).

사용법:
  python3 -I tools/blocklists/publish.py --rules Tiptoe/ContentRules --youtube tools/blocklists/youtube.json --out <폴더>

<폴더>에 ads.json·privacy.json·cookies.json·blocked-hosts.txt·manifest.json을 만든다.
이 폴더를 두잇랩 홈페이지의 /products/tiptoe/rules/ 에 그대로 올린다(정적 파일, 서버 코드 없음).
manifest의 version은 목록을 만든 시각으로 시작해야 한다(앱은 앱에 든 목록보다 새로울 때만 받은 것을 쓴다).
"""
import argparse
import hashlib
import json
import shutil
from pathlib import Path


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--rules", required=True)
    p.add_argument("--youtube", required=True)
    p.add_argument("--out", required=True)
    a = p.parse_args()
    rules, out = Path(a.rules), Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    meta = json.loads((rules / "metadata.json").read_text())
    lists = {}
    # 버전에 날짜가 없는 목록(쿠키 배너 목록 등)은 묶은 시각을 붙인다: 앱은 날짜로 새 것인지 판단한다.
    import datetime
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d%H%M")
    for name in ("ads", "privacy", "cookies"):
        src = rules / f"{name}.json"
        shutil.copyfile(src, out / src.name)
        info = meta[name]
        version = info["version"] or ""
        if not any(len(part) >= 12 and part[:12].isdigit() for part in version.replace("+", " ").split()):
            version = (version + "+" if version else "") + stamp
        lists[name] = {"version": version, "file": src.name, "sha256": sha256(src),
                       "hash": info["hash"], "rules": info["rules"]}
    hosts = rules / "blocked-hosts.txt"
    shutil.copyfile(hosts, out / hosts.name)
    youtube = json.loads(Path(a.youtube).read_text())
    manifest = {
        "schema": 1,
        "published": stamp,
        "lists": lists,
        "blockedHosts": {"version": max(v["version"] for v in lists.values()), "file": hosts.name,
                         "sha256": sha256(hosts), "hash": sha256(hosts)[:16], "rules": 0},
        "youtube": {"keys": youtube["keys"], "messageKeys": youtube["messageKeys"]},
    }
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
    # 서명(Ed25519): 앱은 manifest.json.sig가 맞아야 목록을 쓴다. 개인 키는 ~/.config/tiptoe/rules-signing.key
    import subprocess
    here = Path(__file__).resolve().parent
    subprocess.run(["swift", str(here / "sign.swift"), "sign", str(out / "manifest.json")], check=True)
    print(json.dumps({k: v["version"] for k, v in lists.items()}))


if __name__ == "__main__":
    main()
