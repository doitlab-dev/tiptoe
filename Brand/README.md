# Tiptoe 브랜드 파일

| 파일 | 쓰는 곳 |
| --- | --- |
| `tiptoe-wordmark.svg` | 워드마크(잉크 #302149). 밝은 배경 |
| `tiptoe-wordmark-white.svg` | 워드마크(흰색). 어두운 배경 |
| `tiptoe-lockup.svg` | 심볼 + 워드마크 가로형. 밝은 배경 (웹사이트 헤더, 소개 페이지) |
| `tiptoe-lockup-dark.svg` | 가로형, 어두운 배경용 |
| 심볼 원본 | `../gpt/tiptoe-symbol.svg` |
| 앱 아이콘 | `../Tiptoe/Assets.xcassets/AppIcon.appiconset/` (라이트·다크·틴트 1024px) |

- 워드마크: 2026-11-23 **D안 확정**(B안 Fredoka에서 변경). Baloo 2 ExtraBold(800), 소문자 `tiptoe`, 자간 -0.016em. 글자를 윤곽선(벡터 패스)으로 바꿔서 글꼴이 없어도 똑같이 보인다.
- 글꼴 라이선스: Baloo 2는 SIL Open Font License 1.1(`Baloo2-OFL.txt`). 로고 사용 가능.
- 다시 만들기: `tools/make_wordmark.py <Baloo2[wght].ttf> gpt/tiptoe-symbol.svg Brand 800 -0.016` (fontTools 필요). 글꼴은 github.com/google/fonts `ofl/baloo2`.
- 금지: 회전, 좌우 반전, 글자 간격·비율 임의 변경, 외곽선·그림자 추가, 대비가 부족한 배경. 심볼 규칙은 브랜드 가이드(`../gpt/`)를 따른다.
