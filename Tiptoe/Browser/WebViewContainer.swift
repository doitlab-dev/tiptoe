import SwiftUI
import UIKit
import WebKit

/// 선택된 탭의 WKWebView를 보여 주는 고정 틀. 탭이 바뀌어도 이 틀은 그대로 두고 안의 웹뷰만 바꾼다.
///
/// 이전 웹뷰를 곧바로 떼어내면, 그 웹뷰가 처리 중이던 터치(예: 링크를 눌러 새 창이 열릴 때)가
/// 창에서 사라진 뷰를 가리키게 되어 UIKit이 크래시한다(`UIGestureRecognizer _delayTouchesForEvent`).
/// 그래서 이전 웹뷰는 숨기고 터치만 막아 두었다가 잠시 뒤에 뗀다.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> HostView { HostView() }

    func updateUIView(_ host: HostView, context: Context) {
        host.show(webView)
    }

    final class HostView: UIView {
        private weak var current: WKWebView?

        /// 크기가 정해진 뒤 바 자리(obscuredContentInsets, iOS 26+)를 다시 넣는다. 크기 0일 때 넣은 값은 적용되지 않는다.
        override func layoutSubviews() {
            super.layoutSubviews()
            (current?.navigationDelegate as? BrowserTab)?.applyObscuredInset()
        }

        func show(_ webView: WKWebView) {
            guard current !== webView else { return }
            let previous = current
            current = webView

            if webView.superview !== self {
                webView.removeFromSuperview()
                webView.frame = bounds
                webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(webView)
            } else {
                bringSubviewToFront(webView)
            }
            webView.isHidden = false
            webView.isUserInteractionEnabled = true

            guard let previous else { return }
            previous.isUserInteractionEnabled = false
            previous.isHidden = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self, weak previous] in
                guard let self, let previous, previous !== self.current, previous.superview === self else { return }
                previous.removeFromSuperview()
            }
        }
    }
}
