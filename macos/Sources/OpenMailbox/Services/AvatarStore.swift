import AppKit
import CryptoKit

/// Contact pictures, like on mobile: Gravatar, else the icon of the sender's company website, else
/// initials. Results, including misses, are cached on disk for a month.
actor AvatarStore {
    static let shared = AvatarStore()

    private static let lifetime: TimeInterval = 30 * 24 * 3600
    private static let publicMailDomains: Set<String> = [
        "gmail.com", "googlemail.com", "yahoo.com", "yahoo.fr", "ymail.com", "outlook.com", "hotmail.com", "hotmail.fr",
        "live.com", "msn.com", "icloud.com", "me.com", "mac.com", "aol.com", "proton.me", "protonmail.com", "gmx.com",
        "gmx.de", "gmx.net", "web.de", "yandex.ru", "mail.ru", "orange.fr", "free.fr", "laposte.net", "wanadoo.fr", "sfr.fr",
    ]

    private var memory: [String: NSImage?] = [:]
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private let directory = AppInfo.cacheDirectory.appendingPathComponent("avatars", isDirectory: true)
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    func image(for email: String) async -> NSImage? {
        let email = email.lowercased().trimmingCharacters(in: .whitespaces)
        if let cached = memory[email] { return cached }
        if let running = inFlight[email] { return await running.value }
        let task = Task { await self.resolve(email) }
        inFlight[email] = task
        let image = await task.value
        inFlight[email] = nil
        memory[email] = image
        return image
    }

    private func resolve(_ email: String) async -> NSImage? {
        let name = Self.sha256(email)
        let file = directory.appendingPathComponent(name)
        let miss = directory.appendingPathComponent(name + ".none")
        if let image = cached(file) { return image }
        if fresh(miss) { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for url in sources(for: email) {
            if let data = await fetch(url), let image = NSImage(data: data), image.size.width >= 16 {
                try? data.write(to: file)
                return image
            }
        }
        FileManager.default.createFile(atPath: miss.path, contents: Data())
        return nil
    }

    private func sources(for email: String) -> [URL] {
        var urls = [URL(string: "https://gravatar.com/avatar/\(Self.sha256(email))?s=128&d=404")!]
        if let domain = Addresses.domain(of: email), !Self.publicMailDomains.contains(domain) {
            let organization = Addresses.organizationDomain(domain)
            urls.append(URL(string: "https://\(organization)/apple-touch-icon.png")!)
            urls.append(URL(string: "https://www.\(organization)/apple-touch-icon.png")!)
            urls.append(URL(string: "https://\(organization)/favicon.ico")!)
        }
        return urls
    }

    private func fetch(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.hasPrefix("image/") == true || url.pathExtension == "ico",
              data.count < 512 * 1024 else { return nil }
        return data
    }

    private func fresh(_ file: URL) -> Bool {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return false }
        return Date().timeIntervalSince(date) < Self.lifetime
    }

    private func cached(_ file: URL) -> NSImage? {
        fresh(file) ? NSImage(contentsOf: file) : nil
    }

    private static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
