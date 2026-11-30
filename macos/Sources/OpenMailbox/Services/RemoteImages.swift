import CryptoKit
import Foundation
import OSLog
import WebKit

private let imageLog = Logger(subsystem: "io.github.openmailbox.macos", category: "images")

/// Remote images in messages, kept on disk so a message opens with its images at once. When remote
/// content is allowed, the reader's `src`/`background` addresses are rewritten to the app's own
/// scheme, served from the cache (downloading on a miss). Addresses that are not rewritten, such
/// as `srcset` or CSS, still load from the network as before.
enum RemoteImages {
    static let scheme = "omb-image"
    static let imagesPerMessage = 30

    private static let attribute = try! NSRegularExpression(
        pattern: #"(<[a-z][a-z0-9]*\b[^>]*?\b(?:src|background)\s*=\s*)(["'])(https?://[^"'<>\s]+)\2"#,
        options: [.caseInsensitive]
    )

    /// The image addresses a message loads, de-duplicated, at most `imagesPerMessage`.
    static func urls(in html: String) -> [URL] {
        var seen: Set<URL> = []
        var urls: [URL] = []
        for match in attribute.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range(at: 3), in: html), let url = URL(string: decodeEntities(String(html[range]))),
                  seen.insert(url).inserted else { continue }
            urls.append(url)
            if urls.count == imagesPerMessage { break }
        }
        return urls
    }

    /// Points image addresses at the cache.
    static func rewrite(_ html: String) -> String {
        let mutable = NSMutableString(string: html)
        let matches = attribute.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for match in matches.reversed() {
            guard let range = Range(match.range(at: 3), in: html), let url = URL(string: decodeEntities(String(html[range]))) else { continue }
            mutable.replaceCharacters(in: match.range(at: 3), with: cached(url).absoluteString)
        }
        return mutable as String
    }

    static func cached(_ url: URL) -> URL {
        let encoded = Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return URL(string: "\(scheme)://image/\(encoded)")!
    }

    static func original(from url: URL) -> URL? {
        var encoded = url.lastPathComponent.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded), let string = String(data: data, encoding: .utf8),
              let original = URL(string: string), ["http", "https"].contains(original.scheme?.lowercased()) else { return nil }
        return original
    }

    /// Attribute values hold HTML: `&amp;` in an address stands for `&`.
    private static func decodeEntities(_ value: String) -> String {
        value.replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&#x26;", with: "&", options: .caseInsensitive)
    }
}

/// The image cache on disk: one file per address, with its MIME type beside it.
actor ImageStore {
    static let shared = ImageStore()
    static let maxImageBytes = 5 * 1024 * 1024
    static let maxCacheBytes = 300 * 1024 * 1024
    static let maxAge: TimeInterval = 30 * 24 * 3600

    struct Image {
        let data: Data
        let mimeType: String
    }

    private let directory: URL = {
        let directory = AppInfo.cacheDirectory.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    /// No cookies and no shared cache: senders learn only what loading the image tells them.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    private var downloads: [URL: Task<Image?, Never>] = [:]
    private var failed: Set<URL> = []
    private var queue: [URL] = []
    private var draining = false

    func image(for url: URL) async -> Image? {
        let file = file(for: url)
        if let data = try? Data(contentsOf: file), let mimeType = try? String(contentsOf: mimeFile(file), encoding: .utf8) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return Image(data: data, mimeType: mimeType)
        }
        guard !failed.contains(url) else { return nil }
        if let download = downloads[url] { return await download.value }
        let download = Task { await self.download(url, to: file) }
        downloads[url] = download
        let image = await download.value
        downloads[url] = nil
        if image == nil { failed.insert(url) }
        return image
    }

    /// Downloads in the background, four at a time.
    func prefetch(_ urls: [URL]) {
        queue += urls.filter { !failed.contains($0) && !FileManager.default.fileExists(atPath: file(for: $0).path) }
        guard !draining, !queue.isEmpty else { return }
        draining = true
        Task { await drain() }
    }

    private func drain() async {
        while !queue.isEmpty {
            let batch = Array(queue.prefix(4))
            queue.removeFirst(batch.count)
            await withTaskGroup(of: Void.self) { group in
                for url in batch { group.addTask { _ = await self.image(for: url) } }
            }
        }
        draining = false
        prune()
    }

    private func download(_ url: URL, to file: URL) async -> Image? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let mimeType = http.mimeType?.lowercased(), mimeType.hasPrefix("image/"),
                  data.count <= Self.maxImageBytes else { return nil }
            try data.write(to: file, options: .atomic)
            try mimeType.write(to: mimeFile(file), atomically: true, encoding: .utf8)
            return Image(data: data, mimeType: mimeType)
        } catch {
            imageLog.debug("download failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Drops images older than a month, then the least recently used ones over the size limit.
    func prune() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
            .filter({ $0.pathExtension.isEmpty }) else { return }
        let entries = files.compactMap { file -> (URL, Date, Int)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return (file, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }.sorted { $0.1 > $1.1 }
        var total = 0
        let cutoff = Date().addingTimeInterval(-Self.maxAge)
        for (file, date, size) in entries {
            total += size
            guard date < cutoff || total > Self.maxCacheBytes else { continue }
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: mimeFile(file))
        }
    }

    private func file(for url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash)
    }

    private nonisolated func mimeFile(_ file: URL) -> URL {
        file.appendingPathExtension("type")
    }
}

/// Serves `omb-image:` addresses in the reader from `ImageStore`.
@MainActor
final class RemoteImageSchemeHandler: NSObject, WKURLSchemeHandler {
    static let shared = RemoteImageSchemeHandler()

    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    func webView(_ webView: WKWebView, start schemeTask: any WKURLSchemeTask) {
        guard let url = schemeTask.request.url, let original = RemoteImages.original(from: url) else {
            schemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let id = ObjectIdentifier(schemeTask)
        tasks[id] = Task {
            let image = await ImageStore.shared.image(for: original)
            // A task WebKit has stopped must not be answered.
            guard tasks.removeValue(forKey: id) != nil else { return }
            if let image {
                schemeTask.didReceive(URLResponse(url: url, mimeType: image.mimeType, expectedContentLength: image.data.count, textEncodingName: nil))
                schemeTask.didReceive(image.data)
                schemeTask.didFinish()
            } else {
                schemeTask.didFailWithError(URLError(.resourceUnavailable))
            }
        }
    }

    func webView(_ webView: WKWebView, stop schemeTask: any WKURLSchemeTask) {
        tasks.removeValue(forKey: ObjectIdentifier(schemeTask))?.cancel()
    }
}
