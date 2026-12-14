# 필터 목록 갱신

앱에 내장하는 콘텐츠 차단 규칙(`Tiptoe/ContentRules/`)을 만드는 방법.

## 출처와 라이선스

| 목록 | 주소 | 라이선스 (우리가 고른 것) |
| --- | --- | --- |
| EasyList | https://easylist.to/easylist/easylist.txt | CC BY-SA 3.0 (GPLv3와 이중 라이선스 중 선택) |
| EasyPrivacy | https://easylist.to/easylist/easyprivacy.txt | CC BY-SA 3.0 (위와 같음) |
| KoreanList (한국 사이트 광고, 광고 목록에 합침) | https://easylist-downloads.adblockplus.org/koreanlist.txt | CC BY-SA 3.0 (EasyList 라이선스, 위와 같음) |
| YousList (한국 사이트 광고, 광고 목록에 합침) | https://raw.githubusercontent.com/yous/YousList/master/youslist.txt | CC BY 4.0 (출처: yous, https://github.com/yous/YousList) |
| EasyList Cookie List | https://secure.fanboy.co.nz/fanboy-cookiemonster.txt | CC BY 3.0 |
| Tiptoe Unbreak (추적기 목록 뒤에 합침) | `tools/blocklists/tiptoe-unbreak.txt` | Tiptoe(MPL 2.0) |

**Tiptoe Unbreak:** 일반 규칙이 사이트 자체 파일을 막아 사이트가 깨질 때 넣는 예외(`@@`). 추적기 도메인 자체는 그대로 막고 그 사이트 파일만 허용한다. 줄마다 이유를 적는다. 목록을 새로 받지 않고 예외만 바꿀 때는 이 파일의 규칙을 `convert_network`로 변환해 `privacy.json` 끝에 붙이고 `metadata.json`의 hash를 다시 계산한다(12/7 티웨이 때 한 방법).

출처 표기: "The EasyList authors (https://easylist.to/)". 앱의 설정 > 콘텐츠 차단 화면에 표시한다.
변환한 JSON도 CC BY-SA로 공개 저장소에 함께 올린다.

## 갱신 절차

```sh
D=$(mktemp -d)
curl -fsSL -o $D/easylist.txt https://easylist.to/easylist/easylist.txt
curl -fsSL -o $D/easyprivacy.txt https://easylist.to/easylist/easyprivacy.txt
curl -fsSL -o $D/koreanlist.txt https://easylist-downloads.adblockplus.org/koreanlist.txt
curl -fsSL -o $D/youslist.txt https://raw.githubusercontent.com/yous/YousList/master/youslist.txt
curl -fsSL -o $D/cookies.txt https://secure.fanboy.co.nz/fanboy-cookiemonster.txt
python3 -I tools/blocklists/convert.py --out Tiptoe/ContentRules \
  --list ads=$D/easylist.txt,$D/koreanlist.txt,$D/youslist.txt --list privacy=$D/easyprivacy.txt,tools/blocklists/tiptoe-unbreak.txt --list cookies=$D/cookies.txt
```

그다음 시뮬레이터에서 실행해 컴파일 실패가 없는지 확인한다(DEBUG 로그 `[ContentBlocker] ready: ... failure: none`).
목록 버전이 바뀌면 앱이 다음 실행 때 자동으로 다시 컴파일한다.

## 변환기 한계

- 지원: `||domain^`, `|`, `*`, `^`, 옵션 `third-party`·`domain=`·리소스 종류(`~script` 같은 제외형 포함)·`match-case`, 예외 `@@`(`$document`), 요소 숨김 `##`·`~site##`, 사이트별 요소 숨김 예외 `site#@#`.
- `$generichide`·`$elemhide` 예외는 요소 숨김만 끈다(네트워크 차단은 유지). 규칙 순서로 범위를 정한다: 일반 숨김 → generichide → 사이트별 숨김 → elemhide → 네트워크 차단 → 예외 → document.
- 건너뜀: 정규식 규칙, `redirect`·`csp`·`removeparam` 같은 고급 옵션, 확장 CSS(`:has-text` 등), 스크립틀릿(`##+js`).
- 막은 수는 실패한 요청을 차단 도메인 목록과 대조한 근사치다(WebKit이 차단 횟수를 알려주지 않음).

## 원격 갱신 (RuleUpdater)

앱은 하루 한 번까지 `https://doitlab.dev/products/tiptoe/rules/manifest.json`을 확인해, 앱에 든 것보다 새 목록이 있으면 받아 쓴다(설정 > 콘텐츠 차단 > 차단 목록 자동 갱신). 실행 코드는 받지 않고 규칙 JSON·도메인 목록·유튜브 정리 키(문자열)만 받는다.

1. 위 갱신 절차로 `Tiptoe/ContentRules/`를 새로 만든다(버전 문자열은 만든 시각 yyyyMMddHHmm으로 시작해야 앱이 새 것으로 안다).
2. `python3 -I tools/blocklists/publish.py --rules Tiptoe/ContentRules --youtube tools/blocklists/youtube.json --out <폴더>`
3. `<폴더>`를 두잇랩 홈페이지 `public/products/tiptoe/rules/`에 올려 배포한다.
4. 유튜브 광고가 다시 보이면 uBlock 필터의 youtube json-prune 항목을 보고 `youtube.json`의 키만 고쳐 2~3을 한다(앱 업데이트 없이 반영).

시험: DEBUG 빌드에 `-rulesBaseURL http://127.0.0.1:8765/ -rules.lastChecked 0`을 주고 `python3 -m http.server 8765`로 묶음 폴더를 띄운다.

## 원본 목록 점검 (12/10 보안 리포트 M25)

원본 목록(EasyList 등)은 매번 최신을 받으므로, 원본이 변조되면 그대로 들어올 수 있다. 갱신할 때마다:

1. 변환 결과의 규칙 수를 `metadata.json`의 이전 값과 비교한다(크게 줄면 멈추고 확인).
2. 예외 규칙(`ignore-previous-rules`) 수를 비교한다: `python3 -c "import json;print(sum(r['action']['type']=='ignore-previous-rules' for r in json.load(open('Tiptoe/ContentRules/privacy.json'))))"` — 크게 늘었으면 새 예외를 훑어본다.
3. 받은 원본 파일의 sha256을 커밋 메시지에 남긴다(나중에 무엇을 넣었는지 추적).

원격 갱신 묶음은 `publish.py`가 manifest에 Ed25519 서명(`manifest.json.sig`)을 붙인다. 개인 키 `~/.config/tiptoe/rules-signing.key`가 없으면 묶음을 만들 수 없다. 키를 잃어버리면 `sign.swift keygen`으로 새로 만들고 `RuleUpdater.signingPublicKey`를 바꾼 앱 업데이트가 필요하다.
