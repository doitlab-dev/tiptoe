# Third-Party Notices

Tiptoe의 소스 코드는 MPL 2.0입니다. 아래 자료는 각자의 라이선스를 따릅니다.
Tiptoe's source code is MPL 2.0. The following materials keep their own licenses.

## 차단 규칙 / Filter lists — `Tiptoe/ContentRules/`

원본 목록을 `tools/blocklists/convert.py`로 WebKit 콘텐츠 차단 규칙 형식으로 변환해 포함했습니다. 변환한 파일도 원본과 같은 라이선스를 따릅니다.
Converted from the upstream lists into WebKit content rule format with `tools/blocklists/convert.py`. The converted files keep the upstream licenses.

| 목록 / List | 파일 / File | 출처 / Source | 라이선스 / License |
| --- | --- | --- | --- |
| EasyList | `ads.json` | The EasyList authors (https://easylist.to/) | CC BY-SA 3.0 |
| KoreanList | `ads.json` | The EasyList authors (https://easylist.to/) | CC BY-SA 3.0 |
| YousList | `ads.json` | yous (https://github.com/yous/YousList) | CC BY 4.0 |
| EasyPrivacy | `privacy.json` | The EasyList authors (https://easylist.to/) | CC BY-SA 3.0 |
| EasyList Cookie List | `cookies.json` | The EasyList authors (https://easylist.to/) | CC BY 3.0 |

EasyList·EasyPrivacy는 GPLv3와 CC BY-SA 3.0 이중 라이선스이며, Tiptoe는 CC BY-SA 3.0을 선택했습니다.
EasyList and EasyPrivacy are dual-licensed under GPLv3 and CC BY-SA 3.0; Tiptoe uses them under CC BY-SA 3.0.

- CC BY-SA 3.0: https://creativecommons.org/licenses/by-sa/3.0/
- CC BY 3.0: https://creativecommons.org/licenses/by/3.0/
- CC BY 4.0: https://creativecommons.org/licenses/by/4.0/

## 코드 / Code — `Tiptoe/Browser/Reader/Readability.js`

읽기 모드의 본문 뽑기에 Mozilla Readability.js를 수정 없이 포함합니다.
Reader mode bundles Mozilla Readability.js unmodified.

- Readability.js — Copyright (c) 2010 Arc90 Inc, Mozilla (https://github.com/mozilla/readability), Apache License 2.0 (`Tiptoe/Legal/Apache-2.0.txt`)

## 글꼴 / Font — `Brand/`

워드마크는 Baloo 2 (ExtraBold)를 윤곽선으로 바꾼 것입니다. 글꼴 파일은 포함하지 않습니다.
The wordmark is outlined from Baloo 2 (ExtraBold). The font file itself is not included.

- Baloo 2 — Copyright 2019 The Baloo 2 Project Authors (https://github.com/EkType/Baloo2), SIL Open Font License 1.1 (`Brand/Baloo2-OFL.txt`)
