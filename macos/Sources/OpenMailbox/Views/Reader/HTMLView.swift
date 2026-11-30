import AppKit
import SwiftUI
import WebKit

/// Shows one message body. The page runs no script of its own and keeps nothing (no cookies, no
/// cache); the app measures it to size the view, and darkens it in dark mode, from its own script world.
struct HTMLView: NSViewRepresentable {
    let document: String
    let darken: Bool
    @Binding var height: CGFloat
    var openMailto: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ReaderWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        // The text shows as soon as it is parsed; remote images fill in as they arrive. The app's
        // script world reports when the document is ready and whenever its size changes.
        let controller = configuration.userContentController
        controller.add(WeakMessageHandler(context.coordinator), contentWorld: .defaultClient, name: HTML.readerMessageHandler)
        controller.addUserScript(WKUserScript(source: HTML.observeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        configuration.setURLSchemeHandler(RemoteImageSchemeHandler.shared, forURLScheme: RemoteImages.scheme)
        let webView = ReaderWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsLinkPreview = true
        webView.underPageBackgroundColor = .clear
        webView.onWidthChange = { [weak coordinator = context.coordinator] in coordinator?.measure() }
        context.coordinator.webView = webView
        context.coordinator.load(document)
        return webView
    }

    func updateNSView(_ webView: ReaderWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.load(document)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: HTMLView
        weak var webView: WKWebView?
        private var loaded: String?

        init(_ parent: HTMLView) {
            self.parent = parent
        }

        func load(_ document: String) {
            guard document != loaded, let webView else { return }
            loaded = document
            webView.loadHTMLString(document, baseURL: nil)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if action.navigationType == .other, url.absoluteString == "about:blank" || url.scheme == "data" {
                return decisionHandler(.allow)
            }
            decisionHandler(.cancel)
            guard action.navigationType == .linkActivated || action.targetFrame == nil else { return }
            if url.scheme?.lowercased() == "mailto" {
                parent.openMailto(url)
            } else if ["http", "https"].contains(url.scheme?.lowercased()) {
                NSWorkspace.shared.open(url)
            }
        }

        /// "ready" once the document is parsed, before remote images load; "resize" as they arrive.
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let webView, message.webView === webView else { return }
            if message.body as? String == "ready", parent.darken {
                webView.evaluateJavaScript(HTML.darkenScript, in: nil, in: .defaultClient) { _ in }
            }
            measure()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure()
        }

        func measure() {
            webView?.evaluateJavaScript(HTML.fitScript, in: nil, in: .defaultClient) { [weak self] result in
                guard case let .success(value) = result, let height = (value as? NSNumber)?.doubleValue, height > 0 else { return }
                let rounded = CGFloat(height.rounded(.up)) + 2
                if let self, abs(self.parent.height - rounded) > 1 { self.parent.height = rounded }
            }
        }
    }
}

/// The user content controller keeps its handlers alive; this keeps it from keeping the coordinator.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// Lets the reader's scroll view scroll over the message, and reports width changes to refit it.
final class ReaderWebView: WKWebView {
    var onWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(newSize.width - lastWidth) > 1 {
            lastWidth = newSize.width
            onWidthChange?()
        }
    }
}
