import AppKit
import Testing
import WebKit
@testable import OpenMailbox

/// The reader page forbids scripts (CSP and `allowsContentJavaScript = false`); the app's own
/// measuring and darkening scripts must still run, from the client world, or every message would
/// be cut to its initial height.
@Suite @MainActor
struct ReaderPageTests {
    private final class Loader: NSObject, WKNavigationDelegate {
        var finished: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finished?.resume()
            finished = nil
        }
    }

    private func load(_ html: String, width: CGFloat = 400, height: CGFloat = 100) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        let loader = Loader()
        webView.navigationDelegate = loader
        await withCheckedContinuation { continuation in
            loader.finished = continuation
            webView.loadHTMLString(html, baseURL: nil)
        }
        return webView
    }

    private func evaluate(_ script: String, in webView: WKWebView) async throws -> Any? {
        try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
    }

    @Test func measuresTheMessageDespiteItsScriptPolicy() async throws {
        let paragraphs = String(repeating: "<p>Line of a long message.</p>", count: 40)
        let webView = await load(HTML.readerDocument(paragraphs + "<script>document.body.dataset.ran = '1'</script>", allowRemoteContent: false, dark: false))
        let height = try #require(try await evaluate(HTML.fitScript, in: webView) as? NSNumber).doubleValue
        #expect(height > 600)
        // The message's own script never ran.
        let ran = try await evaluate("document.body.dataset.ran || ''", in: webView) as? String
        #expect(ran == "")
    }

    @Test func scalesWideNewslettersToFit() async throws {
        let webView = await load(HTML.readerDocument(#"<table width="1200"><tr><td>Wide</td></tr></table>"#, allowRemoteContent: false, dark: false))
        _ = try await evaluate(HTML.fitScript, in: webView)
        let zoom = try await evaluate("document.getElementById('\(HTML.contentId)').style.zoom", in: webView) as? String
        #expect(Double(zoom ?? "") ?? 1 < 0.5)
    }

    @Test func darkensDarkTextOnDarkPages() async throws {
        let webView = await load(HTML.readerDocument(#"<p id="p" style="color: rgb(0, 0, 0)">Black text</p>"#, allowRemoteContent: false, dark: true))
        _ = try await evaluate(HTML.darkenScript, in: webView)
        let color = try await evaluate("getComputedStyle(document.getElementById('p')).color", in: webView) as? String
        #expect(color != "rgb(0, 0, 0)")
    }

    /// Newsletters often make their page as tall as the view. The height reported must be the
    /// message's own, or the view grows by the 2 points it adds on every pass.
    @Test func ignoresPagesSizedToTheView() async throws {
        let paragraphs = String(repeating: "<p>Line of a long newsletter.</p>", count: 60)
        let html = "<style>html{height:100%} body{min-height:100%}</style><table height=\"100%\"><tr><td>\(paragraphs)</td></tr></table>"
        let webView = await load(HTML.readerDocument(html, allowRemoteContent: false, dark: false), height: 3000)
        let height = try #require(try await evaluate(HTML.fitScript, in: webView) as? NSNumber).doubleValue
        #expect(height > 1000 && height < 2500)
        webView.setFrameSize(NSSize(width: 400, height: height))
        let again = try #require(try await evaluate(HTML.fitScript, in: webView) as? NSNumber).doubleValue
        #expect(again == height)
    }

    @Test func reportsTheScaledHeightOfAWideMessage() async throws {
        let html = #"<table width="1600"><tr><td style="height: 2000px">Wide and tall</td></tr></table>"#
        let webView = await load(HTML.readerDocument(html, allowRemoteContent: false, dark: false))
        let height = try #require(try await evaluate(HTML.fitScript, in: webView) as? NSNumber).doubleValue
        // 400 / 1600 of 2000 points, give or take the page's margins.
        #expect(height > 450 && height < 560)
    }
}
