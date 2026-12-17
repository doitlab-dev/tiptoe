import SwiftUI
import VisionKit

/// 주소 입력 화면의 QR 코드 스캔. 기기 안에서 읽고(VisionKit), 읽은 글자를 주소창에 넣은 것처럼 연다
/// (주소면 그 주소, 아니면 검색). 카메라 화면은 Tiptoe 밖으로 보내지 않는다.
struct QRScannerSheet: View {
    let onFound: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        NavigationStack {
            QRScannerView { text in
                dismiss()
                onFound(text)
            }
            .ignoresSafeArea()
            .navigationTitle("QR 코드 스캔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
        }
    }
}

private struct QRScannerView: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    /// 화면에 붙은 뒤에 시작한다(만들자마자 시작하면 실기기에서 검은 화면으로 조용히 실패하는 경우가 있다).
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        guard !controller.isScanning, !context.coordinator.done else { return }
        DispatchQueue.main.async { try? controller.startScanning() }
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        fileprivate(set) var done = false
        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let code) = item, let text = code.payloadStringValue, !text.isEmpty {
                    done = true
                    scanner.stopScanning()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onFound(text)
                    return
                }
            }
        }
    }
}

extension QRScannerSheet {
    /// 스캔한 글자 처리. 시트가 다 닫힌 뒤에 부른다(닫히는 중에 확인 창을 띄우면 안 뜬다).
    @MainActor
    static func handle(_ scanned: String, open: (URL) -> Void) async {
        let text = scanned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // 주소 QR: 어디로 가는지 보여 주고 연다(QR 피싱, 12/10 보안 리포트 M21). 사용자 정보(google.com@evil.com)는 떼고 보여 준다.
        if var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
           let host = parts.host, !host.isEmpty {
            parts.user = nil
            parts.password = nil
            guard let url = parts.url else { return }
            let shown = url.absoluteString.count > 300 ? String(url.absoluteString.prefix(300)) + "…" : url.absoluteString
            guard await Presenter.choose(title: url.displayHost ?? host, message: shown, buttons: ["열기"]) == 0 else { return }
            open(url)
            return
        }
        // 주소가 아닌 QR(와이파이 암호·OTP·연락처 등)은 검색엔진으로 보내지 않는다(M26). 내용 보기와 복사만.
        let shown = text.count > 1000 ? String(text.prefix(1000)) + "…" : text
        if await Presenter.choose(title: "QR 코드 내용", message: shown, buttons: ["복사"]) == 0 {
            UIPasteboard.general.string = text
        }
    }
}
