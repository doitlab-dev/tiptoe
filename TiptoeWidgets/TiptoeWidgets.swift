import AppIntents
import SwiftUI
import WidgetKit

/// 홈 화면·잠금 화면 위젯과 제어 센터 버튼. 누르면 Tiptoe가 열리며 그 일을 한다(`Shared/QuickActions.swift`).
/// 위젯은 아무 정보도 읽거나 보여 주지 않는다(기록·탭 없음): 늘 같은 버튼만.
@main
struct TiptoeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        QuickWidget()
        NewTabControl()
        PrivateTabControl()
        ScanQRControl()
    }
}

private let accent = Color(red: 0x7A / 255, green: 0x4C / 255, blue: 0xC2 / 255)

struct QuickEntry: TimelineEntry {
    let date: Date
}

struct QuickProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickEntry { QuickEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (QuickEntry) -> Void) { completion(QuickEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickEntry>) -> Void) {
        completion(Timeline(entries: [QuickEntry(date: .now)], policy: .never))
    }
}

struct QuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.doitlab.tiptoe.quick", provider: QuickProvider()) { _ in
            QuickWidgetView()
                .containerBackground(for: .widget) { Color(.systemBackground) }
        }
        .configurationDisplayName("Tiptoe 바로 쓰기")
        .description("검색, 시크릿 탭, QR 스캔을 바로 열어요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct QuickWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: OpenNewTabIntent()) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "magnifyingglass").font(.title2.weight(.semibold))
                }
            }
            .buttonStyle(.plain)
            .widgetAccentable()
            .accessibilityLabel("Tiptoe 검색")
        case .accessoryRectangular:
            Button(intent: OpenNewTabIntent()) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Tiptoe 검색").font(.headline)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { AccessoryWidgetBackground().clipShape(Capsule()) }
            }
            .buttonStyle(.plain)
            .widgetAccentable()
        case .systemMedium:
            VStack(spacing: 10) {
                searchButton
                HStack(spacing: 10) {
                    actionButton("새 탭", "plus", OpenNewTabIntent())
                    actionButton("시크릿", "eye.slash", OpenPrivateTabIntent())
                    actionButton("QR 스캔", "qrcode.viewfinder", ScanQRIntent())
                }
            }
        default:
            VStack(spacing: 8) {
                HStack {
                    Text("tiptoe")
                        .font(.system(.headline, design: .rounded).weight(.heavy))
                        .foregroundStyle(accent)
                    Spacer()
                }
                searchButton
                HStack(spacing: 8) {
                    actionButton(nil, "eye.slash", OpenPrivateTabIntent(), label: "시크릿 탭")
                    actionButton(nil, "qrcode.viewfinder", ScanQRIntent(), label: "QR 스캔")
                }
            }
        }
    }

    private var searchButton: some View {
        Button(intent: OpenNewTabIntent()) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text("검색 또는 주소")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Color(.secondarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func actionButton(_ title: String?, _ icon: String, _ intent: some AppIntent, label: String? = nil) -> some View {
        Button(intent: intent) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                if let title { Text(title).font(.caption2) }
            }
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title ?? label ?? "")
    }
}

// MARK: - 제어 센터

struct NewTabControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.doitlab.tiptoe.control.newTab") {
            ControlWidgetButton(action: OpenNewTabIntent()) {
                Label("Tiptoe 새 탭", systemImage: "magnifyingglass")
            }
        }
        .displayName("Tiptoe 새 탭")
        .description("새 탭을 열고 바로 검색해요.")
    }
}

struct PrivateTabControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.doitlab.tiptoe.control.privateTab") {
            ControlWidgetButton(action: OpenPrivateTabIntent()) {
                Label("Tiptoe 시크릿 탭", systemImage: "eye.slash")
            }
        }
        .displayName("Tiptoe 시크릿 탭")
        .description("기록을 남기지 않는 시크릿 탭을 열어요.")
    }
}

struct ScanQRControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.doitlab.tiptoe.control.qr") {
            ControlWidgetButton(action: ScanQRIntent()) {
                Label("Tiptoe QR 스캔", systemImage: "qrcode.viewfinder")
            }
        }
        .displayName("Tiptoe QR 스캔")
        .description("QR 코드를 읽어 Tiptoe에서 열어요.")
    }
}
