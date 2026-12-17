import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 공유 시트 "깨끗한 링크로": 메신저·SNS에서 받은 링크의 추적 파라미터·추적용 중간 주소·AMP를 지워 복사한다.
/// Tiptoe를 열지 않고 기기 안에서만 처리한다(네트워크 없음). 규칙은 앱과 같은 코드(`Shared/TrackingParameters.swift`).
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel()
        let host = UIHostingController(rootView: CleanLinkView(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load(from: extensionContext?.inputItems as? [NSExtensionItem] ?? []) }
    }
}

@MainActor
@Observable
final class ShareModel {
    enum State {
        case loading
        case cleaned(original: URL, cleaned: URL, removed: Int)
        case notALink
    }
    var state: State = .loading

    func load(from items: [NSExtensionItem]) async {
        let providers = items.flatMap { $0.attachments ?? [] }
        var found: URL?
        // 앱마다 링크를 URL·문자열·바이트·서식 있는 글자로 넘긴다(12/17 리뷰). 모두 글자로 바꿔 첫 웹 주소를 찾는다.
        search: for type in [UTType.url, UTType.plainText] {
            for provider in providers where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                guard let item = try? await provider.loadItem(forTypeIdentifier: type.identifier) else { continue }
                if let url = Self.webLink(from: item) { found = url; break search }
            }
        }
        // 메시지와 함께 온 글(attributedContentText)에만 링크가 있는 경우.
        if found == nil, let text = items.compactMap({ $0.attributedContentText?.string }).first {
            found = Self.firstLink(in: text)
        }
        guard let url = found else {
            state = .notALink
            return
        }
        let cleaned = TrackingParameters.fullyCleaned(url)
        state = .cleaned(original: url, cleaned: cleaned, removed: TrackingParameters.removedCount(from: url, to: cleaned))
    }

    private static func webLink(from item: NSSecureCoding) -> URL? {
        let text: String?
        switch item {
        case let url as URL:
            if isWeb(url) { return url }
            text = url.isFileURL ? nil : url.absoluteString
        case let string as String: text = string
        case let attributed as NSAttributedString: text = attributed.string
        case let data as Data: text = String(data: data.prefix(64 * 1024), encoding: .utf8)
        default: text = nil
        }
        return text.flatMap(firstLink(in:))
    }

    private static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host() != nil
    }

    /// 메시지 글 속 첫 웹 주소.
    private static func firstLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        // 아주 긴 글도 앞부분만 보고, 첫 웹 주소에서 멈춘다(확장 메모리 제한).
        let text = String(text.prefix(64 * 1024))
        var found: URL?
        detector.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            if let url = match?.url, isWeb(url) { found = url; stop.pointee = true }
        }
        return found
    }
}

private let accent = Color(red: 0x7A / 255, green: 0x4C / 255, blue: 0xC2 / 255)

struct CleanLinkView: View {
    let model: ShareModel
    let onDone: () -> Void
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .loading:
                    ProgressView()
                case .notALink:
                    ContentUnavailableView("웹 링크가 아니에요", systemImage: "link.badge.plus",
                                           description: Text("http·https 주소만 정리할 수 있어요."))
                case let .cleaned(original, cleaned, removed):
                    result(original: original, cleaned: cleaned, removed: removed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("깨끗한 링크로")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", action: onDone)
                }
            }
        }
        .tint(accent)
    }

    private func result(original: URL, cleaned: URL, removed: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: removed > 0 ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.title2)
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(removed > 0 ? "추적 항목 \(removed)개를 지웠어요" : "지울 추적 항목이 없어요")
                            .font(.headline)
                        Text("기기 안에서만 정리했어요")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(cleaned.absoluteString)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if removed > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("원래 링크").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Text(original.absoluteString)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                            .truncationMode(.middle)
                    }
                }

                Button {
                    // URL과 글자 둘 다 넣는다(글자만 받는 입력칸에도 붙여 넣어지게).
                    UIPasteboard.general.setItems([[UTType.url.identifier: cleaned, UTType.utf8PlainText.identifier: cleaned.absoluteString]])
                    copied = true
                    Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        onDone()
                    }
                } label: {
                    Label(copied ? "복사했어요" : "깨끗한 링크 복사", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 16))
                .disabled(copied)
            }
            .padding(20)
        }
    }
}
