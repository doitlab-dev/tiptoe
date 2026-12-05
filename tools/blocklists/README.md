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
  --list ads=$D/easylist.txt,$D/koreanlist.txt,$D/youslist.txt --list privacy=$D/easyprivacy.txt --list cookies=$D/cookies.txt
```

그다음 시뮬레이터에서 실행해 컴파일 실패가 없는지 확인한다(DEBUG 로그 `[ContentBlocker] ready: ... failure: none`).
목록 버전이 바뀌면 앱이 다음 실행 때 자동으로 다시 컴파일한다.

## 변환기 한계

- 지원: `||domain^`, `|`, `*`, `^`, 옵션 `third-party`·`domain=`·리소스 종류(`~script` 같은 제외형 포함)·`match-case`, 예외 `@@`(`$document`), 요소 숨김 `##`·`~site##`, 사이트별 요소 숨김 예외 `site#@#`.
- `$generichide`·`$elemhide` 예외는 요소 숨김만 끈다(네트워크 차단은 유지). 규칙 순서로 범위를 정한다: 일반 숨김 → generichide → 사이트별 숨김 → elemhide → 네트워크 차단 → 예외 → document.
- 건너뜀: 정규식 규칙, `redirect`·`csp`·`removeparam` 같은 고급 옵션, 확장 CSS(`:has-text` 등), 스크립틀릿(`##+js`).
- 막은 수는 실패한 요청을 차단 도메인 목록과 대조한 근사치다(WebKit이 차단 횟수를 알려주지 않음).
