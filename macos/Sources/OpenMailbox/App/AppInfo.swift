import Foundation

enum AppInfo {
    /// `OPENMAILBOX_PROFILE=name` keeps separate mail data and keychain items, for tests and trials.
    static let profile = ProcessInfo.processInfo.environment["OPENMAILBOX_PROFILE"].flatMap { $0.isEmpty ? nil : $0 }
    /// The bundle identifier, or a fixed one when running unbundled with `swift run`.
    static let identifier = (Bundle.main.bundleIdentifier ?? "io.github.openmailbox.macos") + (profile.map { ".\($0)" } ?? "")
    static let isBundled = Bundle.main.bundleIdentifier != nil
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    static var dataDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = support.appendingPathComponent(identifier, isDirectory: true).appendingPathComponent("mail", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var cacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = caches.appendingPathComponent(identifier, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func temporaryDirectory(_ name: String) -> URL {
        let directory = cacheDirectory.appendingPathComponent(name, isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
