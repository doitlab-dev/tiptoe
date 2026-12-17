import SwiftUI

/// 방패 버튼 시트: 이 사이트의 보호 현황과 사이트별 설정.
struct SiteSheet: View {
    let tab: BrowserTab
    @Environment(\.dismiss) private var dismiss
    @State private var isClearing = false
    private let settings = SiteSettings.shared
    private let hidden = HiddenElements.shared

    private var host: String { tab.url?.host() ?? "" }

    private var statusText: String {
        let blocker = ContentBlocker.shared
        if let failure = blocker.failure { return failure }
        if blocker.isPreparing { return "차단 목록을 준비하고 있어요 · 업데이트 뒤 처음 한 번, 30초쯤 걸려요" }
        if !settings.isProtectionOn(host, isPrivate: tab.isPrivate) { return "이 사이트에서는 보호가 꺼져 있어요" }
        if tab.isProtectionPaused(for: host) { return "이 탭에서만 잠시 껐어요 · 다른 사이트로 가거나 탭을 닫으면 다시 켜져요" }
        return "광고·추적기 차단이 켜져 있어요 · 막은 수는 근사치예요"
    }

    @State private var showsAllDomains = false

    /// 막은 도메인 목록 (많이 막은 순). 처음엔 5곳만.
    private var blockedDomainsCard: some View {
        let sorted = tab.blockedDomains.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        let shown = showsAllDomains ? sorted : Array(sorted.prefix(5))
        return VStack(alignment: .leading, spacing: 0) {
            Text("막은 곳")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            ForEach(shown, id: \.key) { domain, count in
                HStack {
                    Text(domain).font(.subheadline).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
            }
            if sorted.count > 5 {
                Button(showsAllDomains ? "접기" : "\(sorted.count - 5)곳 더 보기") {
                    withAnimation(.snappy) { showsAllDomains.toggle() }
                }
                .font(.subheadline)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
            }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ProtectionMark(isOn: tab.isProtectionActive, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tab.blockedCount > 0 ? "이 페이지에서 \(tab.blockedCount)개를 막았어요" : "이 페이지에서 막은 항목이 없어요")
                                .font(.body.weight(.semibold))
                            Text(statusText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                pauseCard

                if !tab.blockedDomains.isEmpty { blockedDomainsCard }

                VStack(spacing: 0) {
                    toggleRow("이 사이트에서 보호", "끄면 광고·추적기를 막지 않아요",
                              isOn: Binding(get: { settings.isProtectionOn(host, isPrivate: tab.isPrivate) },
                                            set: { tab.setSiteProtection($0) }))
                    Divider().padding(.leading, 16)
                    toggleRow("JavaScript", "끄면 일부 기능이 동작하지 않을 수 있어요",
                              isOn: Binding(get: { settings.isJavaScriptOn(host, isPrivate: tab.isPrivate) },
                                            set: { settings.setJavaScript($0, for: host, isPrivate: tab.isPrivate); tab.reload() }))
                    Divider().padding(.leading, 16)
                    toggleRow("쿠키 동의 배너 숨기기", "동의 팝업을 자동으로 가려요",
                              isOn: Binding(get: { settings.isCookieBannerHidingOn(host, isPrivate: tab.isPrivate) },
                                            set: { settings.setCookieBannerHiding($0, for: host, isPrivate: tab.isPrivate); tab.reapplyContentRules() }))
                    Divider().padding(.leading, 16)
                    toggleRow("다크 모드", "밝은 사이트를 어둡게 보여 줘요. 원래 어두운 사이트는 그대로예요",
                              isOn: Binding(get: { tab.isDarkModeOn }, set: { tab.setDarkMode($0) }))
                    if !tab.isPrivate {
                        Divider().padding(.leading, 16)
                        toggleRow("흔적 지우기에서 지키기", "켜면 흔적을 지워도 이 사이트 로그인은 남아요",
                                  isOn: Binding(get: { settings.isKeptOnErase(host) },
                                                set: { settings.setKeptOnErase($0, for: host) }))
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                hiddenSection

                Button(role: .destructive) {
                    isClearing = true
                    Task {
                        await tab.clearSiteData()
                        isClearing = false
                        dismiss()
                    }
                } label: {
                    HStack {
                        if isClearing { ProgressView() }
                        Text("이 사이트의 쿠키와 데이터 지우기")
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .disabled(isClearing)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)
        }
        .background(Color(.systemGroupedBackground))
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// 이번만 보호 끄기: 사이트가 깨질 때 이 탭에서만 잠깐 끈다(사이트 예외처럼 계속 남지 않음).
    /// 사이트 보호를 아예 꺼 둔 곳에서는 보이지 않는다.
    @ViewBuilder
    private var pauseCard: some View {
        if settings.isProtectionOn(host, isPrivate: tab.isPrivate) {
            let paused = tab.isProtectionPaused(for: host)
            Button {
                if paused { tab.resumeProtection() } else { tab.pauseProtectionOnce() }
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: paused ? "arrow.clockwise" : "pause.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.tiptoeAccent)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(paused ? "보호 다시 켜기" : "이번만 보호 끄기")
                            .foregroundStyle(.primary)
                        Text(paused ? "이 탭에서 다시 광고·추적기를 막아요" : "페이지가 깨질 때 이 탭에서만 잠깐 꺼요. 다른 사이트로 가거나 탭을 닫으면 다시 켜져요")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .disabled(tab.url == nil)
        }
    }

    /// 이 사이트에서 직접 숨긴 요소들. 하나씩 또는 모두 되돌린다.
    @ViewBuilder
    private var hiddenSection: some View {
        let rules = hidden.rules(for: host, isPrivate: tab.isPrivate)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("숨긴 요소").font(.body.weight(.semibold))
                Text("\(rules.count)").foregroundStyle(.secondary)
                Spacer()
                // 숨긴 요소가 있어도 언제든 더 숨길 수 있게 항상 보여 준다.
                Button(rules.isEmpty ? "요소 숨기기" : "더 숨기기") {
                    dismiss()
                    tab.startPicking()
                }
                .font(.subheadline.weight(.semibold))
                .disabled(tab.url == nil)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            if rules.isEmpty {
                Text("메뉴 > 요소 숨기기로 광고나 배너를 골라 이 사이트에서 계속 숨길 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            }
            ForEach(rules) { rule in
                Divider().padding(.leading, 16)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rule.label.isEmpty ? "요소" : rule.label).font(.subheadline)
                        Text(rule.selector)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if tab.isPrivate && !hidden.isPrivateRule(rule, host: host) {
                        // 일반 탭에서 숨긴 규칙은 시크릿 탭에서 지우지 않는다.
                        Text("일반 탭에서 숨김")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("되돌리기") {
                            hidden.remove(rule, host: host, isPrivate: tab.isPrivate)
                            tab.reloadAfterUnhide()
                        }
                        .font(.subheadline)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
            }
            if rules.filter({ !tab.isPrivate || hidden.isPrivateRule($0, host: host) }).count > 1 {
                Divider().padding(.leading, 16)
                Button("모두 되돌리기", role: .destructive) {
                    hidden.removeAll(host: host, isPrivate: tab.isPrivate)
                    tab.reloadAfterUnhide()
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 48)
            }
        }
        .tint(Color.tiptoeAccent)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 12) {
            FaviconView(image: tab.favicon, host: host, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(host)
                    .font(.headline)
                    .lineLimit(1)
                Label(tab.url?.scheme == "https" ? "보안 연결" : "보안 연결 아님",
                      systemImage: tab.url?.scheme == "https" ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(tab.url?.scheme == "https" ? Color.secondary : Color.orange)
            }
            Spacer()
        }
        .padding(.horizontal, 4)
    }

    private func toggleRow(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(Color.tiptoeAccent)
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
    }
}
