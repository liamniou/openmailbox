import Foundation

enum HTML {
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func fromText(_ text: String) -> String {
        escape(text).replacingOccurrences(of: "\n", with: "<br>")
    }

    private static let linkDetector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Plain text as HTML, with its links made clickable.
    static func linked(_ text: String) -> String {
        var html = ""
        var position = text.startIndex
        for match in linkDetector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let url = match.url else { continue }
            html += escape(String(text[position..<range.lowerBound]))
            html += "<a href=\"\(escape(url.absoluteString))\">\(escape(String(text[range])))</a>"
            position = range.upperBound
        }
        html += escape(String(text[position...]))
        return html.replacingOccurrences(of: "\n", with: "<br>")
    }

    struct Page {
        let background: String
        let text: String
        let quote: String
        let rule: String
        let link: String

        static let light = Page(background: "#ffffff", text: "#1a1a1a", quote: "#555555", rule: "#d0d0d0", link: "#0b6bcb")
        static let dark = Page(background: "#1e1e1e", text: "#ececec", quote: "#aaaaaa", rule: "#48484a", link: "#4ea5ff")
    }

    /// A message body wrapped in a page that runs no script and loads remote content only when allowed,
    /// as on mobile.
    static func readerDocument(_ body: String, allowRemoteContent: Bool, dark: Bool) -> String {
        let page = dark ? Page.dark : Page.light
        let images = allowRemoteContent ? "data: cid: https: http: \(RemoteImages.scheme):" : "data:"
        let body = allowRemoteContent ? RemoteImages.rewrite(body) : body
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src \(images); font-src data:; media-src 'none'; frame-src 'none'; form-action 'none';">
        <style>
        html, body { margin: 0; padding: 0; background: \(page.background); color: \(page.text); }
        a { color: \(page.link); }
        body { padding: 2px 0; font: 13px/1.5 -apple-system, 'Helvetica Neue', sans-serif; overflow-wrap: break-word; }
        img { max-width: 100%; height: auto; }
        pre { white-space: pre-wrap; }
        blockquote { margin: 0 0 0 8px; padding-left: 10px; border-left: 3px solid \(page.rule); color: \(page.quote); }
        #\(contentId) { display: flow-root; }
        </style></head><body><div id="\(contentId)">\(body)</div></body></html>
        """
    }

    /// Lightens dark text and darkens light backgrounds of a message written for a white page.
    /// Ported from the mobile reader; it runs in the app's script world, the page itself runs none.
    static let darkenScript = """
    (function () {
      function adaptColor(color, background) {
        if (color.indexOf('rgb') !== 0) return null;
        var channels = color.match(/[\\d.]+/g);
        var alpha = channels.length > 3 ? Number(channels[3]) : 1;
        if (alpha === 0) return null;
        var r = channels[0] / 255, g = channels[1] / 255, b = channels[2] / 255;
        var luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        if (background !== (luma > 0.5)) return null;
        var max = Math.max(r, g, b), min = Math.min(r, g, b), delta = max - min, sum = max + min;
        var hue = 0, saturation = 0;
        if (delta) {
          saturation = delta / (sum > 1 ? 2 - sum : sum);
          hue = max === r ? (g - b) / delta + (g < b ? 6 : 0) : max === g ? (b - r) / delta + 2 : (r - g) / delta + 4;
        }
        var lightness = background ? 0.11 + (1 - luma) * 0.48 : 0.95 - luma * 0.7;
        return 'hsla(' + Math.round(hue * 60) + ', ' + Math.round(saturation * 100) + '%, ' + Math.round(lightness * 100) + '%, ' + alpha + ')';
      }
      var changes = [];
      Array.prototype.forEach.call(document.querySelectorAll('body, body *'), function (element) {
        var style = getComputedStyle(element);
        changes.push([element, 'color', adaptColor(style.color, false)]);
        changes.push([element, 'background-color', adaptColor(style.backgroundColor, true)]);
        ['top', 'right', 'bottom', 'left'].forEach(function (side) {
          if (parseFloat(style.getPropertyValue('border-' + side + '-width'))) {
            changes.push([element, 'border-' + side + '-color', adaptColor(style.getPropertyValue('border-' + side + '-color'), true)]);
          }
        });
      });
      changes.forEach(function (change) {
        if (change[2]) change[0].style.setProperty(change[1], change[2], 'important');
      });
      return true;
    })();
    """

    static let readerMessageHandler = "reader"

    /// Runs in the app's script world when the document is parsed: says so, then reports size
    /// changes (remote images arriving, zoom to fit) at most every 50 ms.
    static let observeScript = """
    (function () {
      var post = function (kind) { window.webkit.messageHandlers.\(readerMessageHandler).postMessage(kind); };
      post('ready');
      var pending = false;
      new ResizeObserver(function () {
        if (pending) return;
        pending = true;
        setTimeout(function () { pending = false; post('resize'); }, 50);
      }).observe(document.documentElement);
    })();
    """

    /// The element that holds the message, inside the page's body.
    static let contentId = "omb-message"

    /// Scales wide newsletters down to the available width and returns the height of the message.
    /// It measures the message's own element, not the page: many newsletters make their page
    /// `height: 100%` of the view, and measuring that grew the view 2 points per pass, so long
    /// messages unrolled over tens of seconds.
    static let fitScript = """
    (function () {
      var content = document.getElementById('\(contentId)');
      if (!content) return 0;
      content.style.zoom = '1';
      var overflow = content.scrollWidth / document.documentElement.clientWidth;
      if (overflow > 1.02) content.style.zoom = String(1 / overflow);
      return Math.ceil(content.getBoundingClientRect().bottom + 2);
    })();
    """
}
