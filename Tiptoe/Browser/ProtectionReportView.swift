import SwiftUI

/// 주간 보호 리포트: 이번 주 막은 수·지운 추적 꼬리표·HTTPS로 바꾼 수·많이 막은 추적 도메인을 공룡 카드 한 장으로.
/// 모든 값은 기기 안 통계(`ProtectionStats`)에서만 온다. 그림으로 저장·공유할 수 있다(방문한 사이트는 들어가지 않는다).
struct ProtectionReportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    /// 공유 그림에 도메인을 넣을지: 기본은 뺀다. 묶은 도메인에 방문한 사이트(예: 사이트 자체 광고 서버)가 드러날 수 있다(12/17 리뷰).
    @State private var showsDomains = false
    @State private var image: Image?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ProtectionReportCard(showsDomains: true)
                    Toggle("공유 그림에 막은 도메인 넣기", isOn: $showsDomains)
                        .tint(Color.tiptoeAccent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text("막은 도메인에는 방문한 사이트의 광고 서버가 들어 있을 수 있어서 공유 그림에는 기본으로 넣지 않아요. 모든 값은 이 기기 안에서만 셌어요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("주간 보호 리포트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let image {
                        ShareLink(item: image, preview: SharePreview("Tiptoe 주간 보호 리포트", image: image)) {
                            Label("공유", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .task(id: "\(showsDomains)-\(colorScheme)") { render() }
        }
        .tint(Color.tiptoeAccent)
    }

    /// 공유용 그림: 화면과 같은 카드를 정해진 너비로 그린다(사진 앱에 저장도 공유 시트에서).
    private func render() {
        let card = ProtectionReportCard(showsDomains: showsDomains)
            .padding(20)
            .frame(width: 390)
            .background(Color(.systemGroupedBackground))
            .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: card)
        renderer.scale = max(displayScale, 2)
        image = renderer.uiImage.map { Image(uiImage: $0) }
    }
}

struct ProtectionReportCard: View {
    var showsDomains: Bool = true
    private let stats = ProtectionStats.shared

    var body: some View {
        let week = stats.thisWeek
        let total = stats.weekTotal
        let peak = max(week.map(\.count).max() ?? 1, 1)
        let domains = stats.topDomains()
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image("TiptoeSymbol")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("이번 주 보호 리포트")
                        .font(.headline)
                    Text(Self.weekRange)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("\(total.formatted())개")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.tiptoeAccent)
                    .contentTransition(.numericText())
                Text(headline(total: total))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(week, id: \.label) { day in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(day.isToday ? Color.tiptoeAccent : Color.tiptoeAccent.opacity(0.25))
                            .frame(height: max(4, CGFloat(day.count) / CGFloat(peak) * 56))
                        Text(day.label).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 76, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(week.map { "\($0.label) \($0.count)개" }.joined(separator: ", "))

            HStack(spacing: 10) {
                figure(stats.weekCleaned, "추적 꼬리표\n지움", "scissors")
                figure(stats.weekUpgraded, "HTTPS로\n바꿈", "lock")
                figure(stats.weekDomainCount, "막은 추적\n도메인", "eye.slash")
            }

            if showsDomains, !domains.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("가장 많이 막은 곳")
                        .font(.subheadline.weight(.semibold))
                    ForEach(domains, id: \.domain) { item in
                        HStack {
                            Text(item.domain).font(.subheadline).lineLimit(1)
                            Spacer()
                            Text("\(item.count.formatted())").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                ProtectionMark(size: 14)
                Text("tiptoe · Browse quietly. Stay private.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func headline(total: Int) -> String {
        guard total > 0 else { return "이번 주에는 아직 막은 게 없어요" }
        let last = stats.lastWeekTotal
        guard last > 0 else { return "광고·추적기를 막았어요" }
        if total > last { return "지난주보다 \((total - last).formatted())개 더 막았어요" }
        if total < last { return "지난주보다 \((last - total).formatted())개 적게 마주쳤어요" }
        return "지난주와 같은 만큼 막았어요"
    }

    private func figure(_ value: Int, _ label: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(Color.tiptoeAccent)
            Text(value.formatted())
                .font(.title3.weight(.bold).monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.tiptoeAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// "12월 15일 – 21일"
    private static var weekRange: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: Date()),
              let end = calendar.date(byAdding: .day, value: 6, to: interval.start) else { return "" }
        let start = interval.start.formatted(.dateTime.month(.wide).day())
        let sameMonth = calendar.component(.month, from: interval.start) == calendar.component(.month, from: end)
        let endText = sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.wide).day())
        return "\(start) – \(endText)"
    }
}
