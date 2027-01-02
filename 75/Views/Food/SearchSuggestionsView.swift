import SwiftUI
import WebKit

/// The search suggestions Google sends with a searched answer, shown as it
/// made them. Its terms ask for that wherever the answer is shown. Tapping
/// one opens the browser.
struct SearchSuggestionsView: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.defaultWebpagePreferences.allowsContentJavaScript = false
        // Nothing it sets is kept.
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.alwaysBounceVertical = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.loadHTMLString(Self.page(html), baseURL: nil)
    }

    /// Google's piece has no page around it, and without this it's drawn at
    /// desktop width.
    static func page(_ html: String) -> String {
        "<!doctype html><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><body style=\"margin:0\">\(html)</body>"
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var shown: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else { return .allow }
            open(action.request.url)
            return .cancel
        }

        /// Links that ask for a new window.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            open(action.request.url)
            return nil
        }

        private func open(_ url: URL?) {
            guard let url, url.scheme == "https" || url.scheme == "http" else { return }
            UIApplication.shared.open(url)
        }
    }
}
