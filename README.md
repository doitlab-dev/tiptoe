# Tiptoe

**Browse quietly. Stay private.**

WebKit 기반 iOS 프라이버시 브라우저. 광고·추적기·쿠키 배너를 막고, 아무 데이터도 밖으로 보내지 않습니다.
A privacy-focused WebKit browser for iOS. Blocks ads, trackers and cookie banners, and sends no data anywhere.

- App Store: https://apps.apple.com/app/id6838284836
- 소개 / About: https://doitlab.dev/products/tiptoe
- 개인정보 처리방침 / Privacy Policy: https://doitlab.dev/products/tiptoe/privacy/

이 저장소에는 App Store에 배포된 버전의 소스만 올라옵니다. 지금 버전: 1.0.1 (48)
This repository contains the source of released versions only. Current: 1.0.1 (48)

## 기능 / Features

- 탭 그룹, 목록형·카드형 탭 화면 / Tab groups with list and card views
- 광고·추적기·쿠키 동의 배너 차단 (WKContentRuleList), 사이트별 예외 / Content blocking with per-site exceptions
- 추적 파라미터 제거, HTTPS 강제, 안전한 브라우징 / Tracking parameter removal, HTTPS upgrade, fraudulent site warnings
- 시크릿 탭 (데이터 분리) / Private tabs with a separate, non-persistent data store
- 사이트별 JavaScript 끄기 / Per-site JavaScript toggle
- 북마크·기록·다운로드, 새 탭 바로가기 / Bookmarks, history, downloads, new tab shortcuts
- 텔레메트리 없음 / No telemetry, no accounts, no server

## 빌드 / Building

필요 / Requirements: Xcode 26 이상 / or later (최소 지원 / deployment target: iOS 18.4)

1. `Tiptoe.xcodeproj`를 엽니다. / Open `Tiptoe.xcodeproj`.
2. Tiptoe 타깃 > Signing & Capabilities에서 자기 Team을 고르고 Bundle Identifier를 바꿉니다. / Select your own Team and change the Bundle Identifier.
3. 기본 브라우저 권한(`com.apple.developer.web-browser`)은 애플 승인이 필요합니다. 승인이 없으면 Build Settings의 `CODE_SIGN_ENTITLEMENTS`를 비우세요. / The default browser entitlement requires Apple's approval; without it, clear `CODE_SIGN_ENTITLEMENTS`.
4. 실행 / Run.

차단 목록 갱신 방법은 `tools/blocklists/README.md`에 있습니다. / See `tools/blocklists/README.md` to update the filter lists.

## 라이선스 / License

- 소스 코드 / Source code: [Mozilla Public License 2.0](LICENSE)
- 차단 규칙 / Filter lists (`Tiptoe/ContentRules/`): 원본 목록의 라이선스를 따릅니다 / follow their upstream licenses — [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

### 상표 / Trademarks

"Tiptoe" 이름, 로고, 공룡 심볼, 앱 아이콘은 MPL 2.0 대상이 아니며 두잇랩(doitlab)에 권리가 있습니다. 이 코드로 만든 앱을 배포할 때는 다른 이름과 아이콘을 써 주세요.
The "Tiptoe" name, logo, dinosaur symbol and app icon are not licensed under MPL 2.0. If you distribute a build of this code, please use a different name and icon.

새 탭의 인기 사이트 아이콘(`SiteIcon-*`)은 각 회사의 상표입니다. / The popular site icons (`SiteIcon-*`) are trademarks of their respective owners.
