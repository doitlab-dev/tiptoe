import SwiftUI

/// ≡ 메뉴 시트: 위쪽 빠른 버튼 4개 + 목록.
struct MenuSheet: View {
    let tab: BrowserTab
    /// 시트가 닫힌 직후에 실행할 일을 맡긴다 (다음 시트를 바로 띄우기 위해).
    let runAfterDismiss: (@escaping () -> Void) -> Void
    let onNewPrivateTab: () -> Void
    let onShowLibrary: () -> Void
    let onShowDownloads: () -> Void
    let onShowSettings: () -> Void
    /// 사이트 보호 시트 (주소창에서 옮겨 옴: 2026-11-25, 바를 단순하게).
    let onShowSiteSheet: () -> Void
    /// 흔적 지우기 (확인 후 시트를 닫고 실행).
    let onEraseTrail: (TrailEraser.Scope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingErase = false
    @Environment(LibraryStore.self) private var library
    @State private var contentHeight: CGFloat = 600

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    quickButton("뒤로", "chevron.left", enabled: tab.canGoBack) { tab.goBack() }
                    quickButton("앞으로", "chevron.right", enabled: tab.canGoForward) { tab.goForward() }
                    quickButton("새로고침", "arrow.clockwise", enabled: tab.url != nil) { tab.reload() }
                    if let url = tab.url {
                        ShareLink(item: TrackingParameters.shareable(url)) {
                            quickLabel("공유", "square.and.arrow.up")
                        }
                        .buttonStyle(.plain)
                    } else {
                        quickLabel("공유", "square.and.arrow.up").opacity(0.35)
                    }
                }

                card { protectionRow }

                card {
                    if let existing = library.bookmark(for: tab.url) {
                        row("북마크 삭제", "bookmark.slash") {
                            library.delete(existing)
                            dismiss()
                        }
                    } else {
                        row("북마크에 추가", "bookmark") {
                            if let url = tab.url { library.addBookmark(title: tab.title, url: url) }
                            dismiss()
                        }
                        .disabled(tab.url?.host() == nil)  // 받은 문서(file://)는 북마크하지 않는다
                    }
                    Divider().padding(.leading, 52)
                    row("북마크 · 기록", "book") { dismissThen(onShowLibrary) }
                    Divider().padding(.leading, 52)
                    row("다운로드", "arrow.down.circle") { dismissThen(onShowDownloads) }
                    Divider().padding(.leading, 52)
                    row("페이지에서 찾기", "doc.text.magnifyingglass") { dismissThen { tab.showFindInPage() } }
                        .disabled(tab.url == nil)
                    Divider().padding(.leading, 52)
                    row("PDF로 저장", "doc.richtext") { dismissThen { DownloadManager.shared.savePagePDF(from: tab) } }
                        .disabled(tab.url?.host() == nil)
                    Divider().padding(.leading, 52)
                    row(tab.requestsDesktopSite ? "모바일 사이트" : "데스크톱 사이트",
                        tab.requestsDesktopSite ? "iphone" : "desktopcomputer") {
                        dismissThen { tab.toggleDesktopSite() }
                    }
                    .disabled(tab.url?.host() == nil)  // 받은 문서(file://)는 사이트 기능 없음
                    Divider().padding(.leading, 52)
                    row("요소 숨기기", "rectangle.dashed") { dismissThen { tab.startPicking() } }
                        .disabled(tab.url?.host() == nil)  // 받은 문서(file://)는 사이트 기능 없음
                    Divider().padding(.leading, 52)
                    row("PiP로 보기", "pip.enter") {
                        dismissThen {
                            Task {
                                let result = await BackgroundPlayback.shared.enterPictureInPicture(tab)
                                if result != "ok" { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
                            }
                        }
                    }
                    .disabled(tab.url == nil)
                }

                card {
                    HStack(spacing: 14) {
                        Image(systemName: "textformat.size")
                            .foregroundStyle(Color.tiptoeAccent)
                            .frame(width: 24)
                        Text("텍스트 크기")
                        Spacer()
                        HStack(spacing: 0) {
                            Button("작게") { tab.pageZoom -= 0.1 }
                                .font(.footnote)
                                .frame(width: 44, height: 34)
                            Button("\(Int((tab.pageZoom * 100).rounded()))%") { tab.pageZoom = 1 }
                                .font(.subheadline.monospacedDigit())
                                .frame(minWidth: 52, minHeight: 34)
                                .accessibilityHint("100%로 되돌리기")
                            Button("크게") { tab.pageZoom += 0.1 }
                                .font(.body)
                                .frame(width: 44, height: 34)
                        }
                        .foregroundStyle(.primary)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
                    .frame(minHeight: 52)
                }

                card {
                    if let home = Homepage.url {
                        row("홈페이지", "house") {
                            tab.load(home)
                            dismiss()
                        }
                        Divider().padding(.leading, 52)
                    }
                    row("새 시크릿 탭", "eye.slash") { dismissThen(onNewPrivateTab) }
                    Divider().padding(.leading, 52)
                    row("흔적 지우기", "eraser") { isConfirmingErase = true }
                    Divider().padding(.leading, 52)
                    row("설정", "gearshape") { dismissThen(onShowSettings) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .background(Color(.systemGroupedBackground))
        .confirmationDialog("흔적을 지울까요?", isPresented: $isConfirmingErase, titleVisibility: .visible) {
            Button("탭과 데이터 모두 지우기", role: .destructive) { dismissThen { onEraseTrail(.everything) } }
            Button("데이터만 지우기 (탭 유지)", role: .destructive) { dismissThen { onEraseTrail(.dataOnly) } }
        } message: {
            Text("방문 기록, 쿠키, 캐시를 지워요. 북마크와 바로가기는 남아요. 지킬 사이트로 정한 곳은 로그인이 유지돼요.")
        }
        // 메뉴 전체(설정까지)가 한 번에 보이도록 내용 높이에 맞춘다.
        .presentationDetents([.height(contentHeight + 12)])
        .presentationDragIndicator(.visible)
    }

    private func dismissThen(_ action: @escaping () -> Void) {
        runAfterDismiss(action)
        dismiss()
    }

    private func quickButton(_ title: String, _ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            quickLabel(title, icon)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private func quickLabel(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 20))
            Text(title)
                .font(.caption)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 사이트 보호: 이 페이지에서 막은 수와 보호 상태. 누르면 사이트 보호 시트.
    private var protectionRow: some View {
        let host = tab.url?.host() ?? ""
        let isOn = SiteSettings.shared.isProtectionOn(host, isPrivate: tab.isPrivate)
        let blocker = ContentBlocker.shared
        return Button { dismissThen(onShowSiteSheet) } label: {
            HStack(spacing: 14) {
                ProtectionMark(isOn: isOn, size: 20)
                    .frame(width: 24)
                Text("사이트 보호")
                    .foregroundStyle(.primary)
                Spacer()
                if blocker.failure != nil {
                    // 차단 목록 준비에 실패하면 차단 없이 열리고 있다는 걸 바로 보이게(12/10 보안 리포트 M5).
                    Text("오류").foregroundStyle(.orange)
                } else if blocker.isPreparing {
                    ProgressView().controlSize(.small)
                    Text("준비 중").foregroundStyle(.secondary)
                } else {
                    Text(!isOn ? "꺼짐" : tab.blockedCount > 0 ? "\(tab.blockedCount)개 막음" : "켜짐")
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(tab.url?.host() == nil)  // 받은 문서(file://)는 사이트 기능 없음
    }

    private func row(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .foregroundStyle(Color.tiptoeAccent)
                    .frame(width: 24)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
