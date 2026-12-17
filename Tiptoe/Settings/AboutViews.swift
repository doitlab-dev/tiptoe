import SwiftUI

/// 설정 > 정보 > 개인정보 처리방침 (앱 안에서 보는 판). 웹 판은 doitlab.dev/tiptoe/privacy에 같은 내용을 올린다.
struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("최종 수정: 2026년 12월 7일")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                section("요약", """
                Tiptoe는 개인정보를 수집하지 않아요. 계정이 없고, 분석·광고 SDK를 넣지 않았고, 사용 기록이나 통계를 개발자에게 보내지 않아요.
                """)

                section("기기에만 저장되는 정보", """
                열린 탭, 북마크, 방문 기록, 사이트별 설정, 쿠키와 사이트 데이터, 파비콘, 막은 항목 통계는 이 기기 안에 저장돼요(북마크·바로가기·설정은 iCloud 동기화를 켜면 내 iCloud에도). \
                메뉴 > 사이트별 설정 · 데이터 > 데이터 관리나 메뉴 > 흔적 지우기로 언제든 지울 수 있고, 앱을 삭제하면 함께 지워져요. \
                시크릿 탭의 쿠키·사이트 데이터는 시크릿 탭을 모두 닫으면 지워지고, 방문 기록에는 처음부터 남지 않아요.
                • 탭 그룹의 "로그인 따로 쓰기"를 켜면 그 그룹의 쿠키·사이트 데이터를 이 기기 안의 별도 저장소에 보관해요. 끄거나 그룹을 해제하면 지워요.
                • 주간 보호 리포트용으로 날짜별 막은 수·지운 추적 꼬리표 수·HTTPS로 바꾼 수와 이번 주·지난주에 막은 추적 도메인 목록을 기기 안에만 남겨요(시크릿 탭 제외, 흔적 지우기 때 도메인 목록도 지워요). 리포트 그림은 직접 공유할 때만 밖으로 나가요.
                • 읽기 모드, 링크의 추적 항목 미리보기, 공유 시트의 "깨끗한 링크로", 위젯·단축어는 모두 기기 안에서만 처리하고 아무 데도 보내지 않아요. "깨끗한 링크로"는 정리한 링크를 클립보드에 복사만 해요.
                """)

                section("외부와 주고받는 정보", """
                • 방문한 웹사이트: 다른 브라우저와 마찬가지로 사이트와 직접 통신해요.
                • 검색엔진: 주소창에서 검색하면 검색어가 설정에서 고른 검색엔진으로 전송돼요. 입력하는 동안 글자를 보내는 자동완성은 쓰지 않아요.
                • 파비콘: 사이트 아이콘은 방문한 사이트(또는 그 사이트가 지정한 아이콘 주소)나 새 탭 바로가기로 추가한 사이트에서 쿠키 없이 직접 받아요. 시크릿 탭의 아이콘은 저장하지 않아요. 다른 회사의 아이콘 서비스를 쓰지 않아요.
                • 안전한 브라우징: 켜져 있으면 Apple이 제공하는 사기성 웹사이트 경고 기능(WebKit)을 써요. 이 기능의 처리는 Apple의 개인정보 처리방침을 따르며, 설정에서 끌 수 있어요.
                • 광고·추적기 차단 목록: 앱 안에 들어 있어요. 메뉴 > 보호 > 차단 목록 자동 갱신이 켜져 있으면 하루에 한 번까지 두잇랩 홈페이지(doitlab.dev)에서 새 목록 파일을 받아요. 파일을 받기만 하고 기기·사용 정보를 보내지 않으며, 쿠키를 쓰지 않아요. 다른 웹 요청처럼 접속한 IP 주소가 호스팅 서버의 접속 기록에 잠시 남을 수 있어요. 끄면 앱에 든 목록만 써요.
                • 충돌 보고: iOS 설정에서 "앱 개발자와 공유"를 켠 경우에만 Apple을 통해 익명 충돌 보고서가 전달될 수 있어요.
                """)

                section("기기 권한", """
                • 카메라·마이크: 웹사이트가 사진·영상 촬영이나 통화를 요청할 때만, iOS가 묻고 허용한 경우에 그 사이트에서 써요. 녹화·녹음 내용을 Tiptoe가 따로 저장하거나 보내지 않아요. 주소 입력 화면의 QR 코드 스캔은 카메라 화면을 기기 안에서만 읽고 저장하거나 보내지 않아요.
                • Face ID·기기 암호: 앱 잠금을 켜면 잠금을 풀 때 iOS가 확인하고, Tiptoe는 성공 여부만 받아요. 얼굴 정보에 접근하지 않아요.
                • 위치: 지도처럼 위치를 쓰는 웹사이트가 요청하면, 앱을 쓰는 동안 허용한 경우에만 그 사이트에 알려요. Tiptoe가 위치를 저장하거나 보내지 않아요.
                • 사진: 웹페이지의 이미지를 저장할 때 사진 앱에 추가만 해요. 사진 보관함을 읽지 않아요. 새 탭 배경은 사진 선택 창에서 직접 고른 한 장만 받아 이 기기 안에 저장해요.
                • 로컬 네트워크: 같은 Wi-Fi에 있는 기기(공유기·NAS 등)의 웹페이지 아이콘을 받을 때 써요.
                • 다운로드: 일반 탭에서 받은 파일은 이 기기의 Tiptoe 다운로드 폴더(파일 앱에서도 보임)에 저장돼요. 메뉴 > 다운로드에서 지울 수 있어요. 시크릿 탭에서 받은 파일은 기기에 남기지 않아요.
                """)

                section("iCloud 동기화", """
                메뉴 > iCloud 동기화를 켜면 북마크·북마크 폴더·새 탭 바로가기와 일부 설정(검색엔진·차단 설정, 보호·JavaScript 예외·확대·흔적 지우기에서 지킬 사이트로 정한 도메인 목록 등)이 내 iCloud 계정(Apple CloudKit 개인 저장소, 키-값 저장소)에 저장돼 같은 Apple 계정의 기기끼리 맞춰져요. 개발자 서버를 거치지 않고 개발자는 이 데이터를 볼 수 없어요. 방문 기록·열린 탭·쿠키는 동기화하지 않아요. 기본값은 꺼짐이에요.
                """)

                section("변경과 문의", """
                이 방침이 바뀌면 앱 업데이트와 함께 알려 드려요. 문의는 swahn@doitlab.dev 로 보내 주세요.
                """)

                Link(destination: URL(string: "https://doitlab.dev/products/tiptoe/privacy/")!) {
                    Label("웹에서 전체 방침 보기", systemImage: "safari")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(Color.tiptoeAccent)
            }
            .padding(20)
        }
        .navigationTitle("개인정보 처리방침")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(body).font(.subheadline).lineSpacing(4).foregroundStyle(.primary.opacity(0.85))
        }
    }
}

/// 설정 > 정보 > 라이선스 · 오픈소스 고지.
struct LicensesView: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    LicenseTextView(title: "Mozilla Public License 2.0", resource: "MPL-2.0")
                } label: {
                    LabeledContent("Tiptoe", value: "MPL 2.0")
                }
            } footer: {
                Text("Tiptoe 소스 코드는 Mozilla Public License 2.0으로 공개될 예정이에요.")
            }

            Section {
                NavigationLink {
                    LicenseTextView(title: "Apache License 2.0", resource: "Apache-2.0")
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Readability.js")
                        Text("Copyright (c) 2010 Arc90 Inc, Mozilla\nApache License 2.0. 읽기 모드의 본문 뽑기에 써요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("포함한 코드")
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("EasyList · EasyPrivacy · KoreanList")
                    Text("The EasyList authors (https://easylist.to/)\nCreative Commons Attribution-ShareAlike 3.0. Tiptoe용 차단 규칙 형식으로 변환해 포함했고, 변환한 목록도 같은 라이선스를 따라요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("EasyList Cookie List")
                    Text("The EasyList authors (https://easylist.to/)\nCreative Commons Attribution 3.0.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("YousList")
                    Text("yous (https://github.com/yous/YousList)\nCreative Commons Attribution 4.0. Tiptoe용 차단 규칙 형식으로 변환해 포함했어요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Link("CC BY-SA 3.0 전문", destination: URL(string: "https://creativecommons.org/licenses/by-sa/3.0/")!)
                Link("CC BY 3.0 전문", destination: URL(string: "https://creativecommons.org/licenses/by/3.0/")!)
                Link("CC BY 4.0 전문", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            } header: {
                Text("광고·추적기 차단 목록")
            }
        }
        .navigationTitle("라이선스")
    }
}

private struct LicenseTextView: View {
    let title: String
    let resource: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var text: String {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
              let content = try? String(contentsOf: url, encoding: .utf8) else { return "라이선스 파일을 찾지 못했어요." }
        return content
    }
}

/// 설정 > 정보 > Tiptoe 정보.
struct AboutTiptoeView: View {
    let version: String

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image("TiptoeSymbol")
                        .resizable()
                        .scaledToFit()
                        .padding(14)
                        .frame(width: 80, height: 80)
                        .background(Color(red: 1, green: 0.98, blue: 0.97), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityHidden(true)
                    Image("TiptoeWordmark")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 30)
                        .accessibilityLabel("Tiptoe")
                    Text("버전 \(version)").font(.footnote).foregroundStyle(.secondary)
                    Text("Browse quietly. Stay private.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }
            Section {
                Link(destination: URL(string: "https://doitlab.dev/")!) {
                    LabeledContent("만든 곳", value: "두잇랩 · doitlab.dev")
                }
                Link(destination: URL(string: "mailto:swahn@doitlab.dev")!) {
                    LabeledContent("문의", value: "swahn@doitlab.dev")
                }
                LabeledContent("소스 코드", value: "공개 예정")
            }
        }
        .navigationTitle("Tiptoe 정보")
        .navigationBarTitleDisplayMode(.inline)
    }
}
