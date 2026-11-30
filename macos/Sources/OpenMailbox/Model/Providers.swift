import Foundation
import MailCore

/// Sign-in presets, the same as on mobile (src/features/accounts/providers.ts).
struct MailProvider: Identifiable, Hashable {
    enum Kind: String, Hashable { case google, icloud, ovhcloud, ionos, yahoo, other }

    let kind: Kind
    let name: String
    let domains: [String]
    let symbol: String
    let tint: String
    let appPasswordHelp: URL?
    let servers: ServerConfig?
    let editableServers: Bool

    var id: String { kind.rawValue }

    static func == (lhs: MailProvider, rhs: MailProvider) -> Bool { lhs.kind == rhs.kind }
    func hash(into hasher: inout Hasher) { hasher.combine(kind) }

    static func servers(_ imap: String, _ smtp: String, smtpPort: UInt16 = 465) -> ServerConfig {
        ServerConfig(
            imap: ServerEndpoint(host: imap, port: 993, security: .tls),
            smtp: ServerEndpoint(host: smtp, port: smtpPort, security: smtpPort == 587 ? .startTls : .tls),
            username: "",
            smtpUsername: nil
        )
    }

    static let all: [MailProvider] = [
        MailProvider(kind: .google, name: "Google", domains: ["gmail.com", "googlemail.com"], symbol: "g.circle.fill", tint: "#EA4335",
                     appPasswordHelp: URL(string: "https://support.google.com/accounts/answer/185833"),
                     servers: servers("imap.gmail.com", "smtp.gmail.com"), editableServers: false),
        MailProvider(kind: .icloud, name: "iCloud", domains: ["icloud.com", "me.com", "mac.com"], symbol: "icloud.fill", tint: "#3693F3",
                     appPasswordHelp: URL(string: "https://support.apple.com/102654"),
                     servers: servers("imap.mail.me.com", "smtp.mail.me.com", smtpPort: 587), editableServers: false),
        MailProvider(kind: .ovhcloud, name: "OVHcloud", domains: [], symbol: "cloud.fill", tint: "#123F6D",
                     appPasswordHelp: nil, servers: nil, editableServers: false),
        MailProvider(kind: .ionos, name: "IONOS", domains: [], symbol: "server.rack", tint: "#003D8F",
                     appPasswordHelp: nil, servers: servers("imap.ionos.fr", "smtp.ionos.fr"), editableServers: false),
        MailProvider(kind: .yahoo, name: "Yahoo", domains: ["yahoo.com", "yahoo.fr", "ymail.com"], symbol: "y.circle.fill", tint: "#6001D2",
                     appPasswordHelp: URL(string: "https://help.yahoo.com/kb/SLN15241.html"),
                     servers: servers("imap.mail.yahoo.com", "smtp.mail.yahoo.com"), editableServers: false),
        MailProvider(kind: .other, name: "Other", domains: [], symbol: "envelope.fill", tint: "#8E8E93",
                     appPasswordHelp: nil, servers: nil, editableServers: true),
    ]

    static func forAddress(_ email: String) -> MailProvider? {
        guard let domain = Addresses.domain(of: email) else { return nil }
        return all.first { $0.domains.contains(domain) }
    }

    /// The provider name shown for an existing account, from its IMAP host.
    static func name(forHost host: String) -> String {
        let brand = { (host: String) in Addresses.organizationDomain(host).split(separator: ".").first.map(String.init) ?? host }
        let hostBrand = brand(host.lowercased())
        if let offer = OVHOffer.all.first(where: { brand($0.servers.imap.host) == hostBrand }) {
            let kind = { (host: String) in String(host.split(separator: ".").first ?? "").trimmingCharacters(in: .decimalDigits) }
            let exact = OVHOffer.all.first { kind($0.servers.imap.host) == kind(host.lowercased()) }
            return "OVHcloud \((exact ?? offer).name)"
        }
        if let provider = all.first(where: { $0.servers.map { brand($0.imap.host) } == hostBrand }) { return provider.name }
        return Addresses.organizationDomain(host)
    }
}

struct OVHOffer: Identifiable, Hashable {
    let id: String
    let name: String
    let servers: ServerConfig
    let editableHost: Bool

    static func == (lhs: OVHOffer, rhs: OVHOffer) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static let all: [OVHOffer] = [
        OVHOffer(id: "mxplan", name: "MX Plan", servers: MailProvider.servers("ssl0.ovh.net", "ssl0.ovh.net"), editableHost: false),
        OVHOffer(id: "emailpro", name: "Email Pro", servers: MailProvider.servers("pro1.mail.ovh.net", "pro1.mail.ovh.net", smtpPort: 587), editableHost: true),
        OVHOffer(id: "exchange", name: "Hosted Exchange", servers: MailProvider.servers("ex5.mail.ovh.net", "ex5.mail.ovh.net", smtpPort: 587), editableHost: true),
        OVHOffer(id: "zimbra", name: "Zimbra", servers: MailProvider.servers("zimbra1.mail.ovh.net", "zimbra1.mail.ovh.net", smtpPort: 587), editableHost: true),
    ]
}
