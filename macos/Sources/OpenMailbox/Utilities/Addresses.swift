import Foundation
import MailCore

enum Addresses {
    private static let emailPattern = try! NSRegularExpression(pattern: #"^[^\s@<>,;"]+@[^\s@<>,;"]+\.[^\s@<>,;"]+$"#)

    static func isEmail(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return emailPattern.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil
    }

    static func displayName(_ address: Address?) -> String {
        guard let address else { return "" }
        if let name = address.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return address.email
    }

    /// `Name <email>` when there is a name, else the bare address.
    static func format(_ address: Address) -> String {
        guard let name = address.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return address.email }
        let quoted = name.rangeOfCharacter(from: CharacterSet(charactersIn: ",;<>\"@")) != nil
        return quoted ? "\"\(name.replacingOccurrences(of: "\"", with: ""))\" <\(address.email)>" : "\(name) <\(address.email)>"
    }

    static func format(_ addresses: [Address]) -> String {
        addresses.map(format).joined(separator: ", ")
    }

    /// Parses a comma or semicolon separated list of `Name <email>`, `"Name" <email>` or bare addresses.
    static func parse(_ text: String) -> [Address] {
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var inAngle = false
        for character in text {
            if ",;\n".contains(character) && !inQuotes && !inAngle {
                parts.append(current)
                current = ""
                continue
            }
            if character == "\"" { inQuotes.toggle() }
            if character == "<" { inAngle = true }
            if character == ">" { inAngle = false }
            current.append(character)
        }
        parts.append(current)
        return parts.compactMap(parseOne)
    }

    private static func parseOne(_ part: String) -> Address? {
        let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let open = trimmed.lastIndex(of: "<"), let close = trimmed.lastIndex(of: ">"), open < close {
            let email = trimmed[trimmed.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            let name = trimmed[..<open].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"")))
            return Address(name: name.isEmpty ? nil : name, email: email)
        }
        return Address(name: nil, email: trimmed)
    }

    static func invalid(_ addresses: [Address]) -> [Address] {
        addresses.filter { !isEmail($0.email) }
    }

    static func without(_ addresses: [Address], _ excluded: [String]) -> [Address] {
        var seen = Set(excluded.map { $0.lowercased() })
        return addresses.filter { seen.insert($0.email.lowercased()).inserted }
    }

    static func initials(_ address: Address?) -> String {
        let name = displayName(address)
        let words = name.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "_" || $0 == "-" || $0 == "@" })
        let letters = words.prefix(2).compactMap { $0.first(where: \.isLetter) }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    static func domain(of email: String) -> String? {
        guard let at = email.lastIndex(of: "@") else { return nil }
        let domain = email[email.index(after: at)...].lowercased()
        return domain.isEmpty ? nil : domain
    }

    /// The registrable part of a host name: `mail.example.co.uk` gives `example.co.uk`.
    static func organizationDomain(_ host: String) -> String {
        let labels = host.lowercased().split(separator: ".")
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let secondLevel = labels[labels.count - 2]
        let keep = secondLevel.count <= 3 && ["co", "com", "net", "org", "gov", "ac", "edu", "ne", "or"].contains(String(secondLevel)) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }
}
