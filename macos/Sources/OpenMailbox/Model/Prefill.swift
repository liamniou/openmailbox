import Foundation
import MailCore

enum ComposeMode: String, Codable, Hashable {
    case new, reply, replyAll, forward

    var title: String {
        switch self {
        case .new: "New Message"
        case .reply, .replyAll: "Reply"
        case .forward: "Forward"
        }
    }
}

struct ComposePrefill: Equatable {
    var to: [Address]
    var cc: [Address]
    var subject: String
    /// The attribution or forwarded header that opens the quote.
    var attribution: String
}

/// Ported from the mobile composer (src/features/composer/prefill.ts).
enum Prefill {
    private static let replyPrefix = try! NSRegularExpression(pattern: #"^(re|aw|réf?)\s*:\s*"#, options: .caseInsensitive)
    private static let forwardPrefix = try! NSRegularExpression(pattern: #"^(fwd?|tr|wg)\s*:\s*"#, options: .caseInsensitive)

    static func prefixed(_ subject: String, forward: Bool) -> String {
        let pattern = forward ? forwardPrefix : replyPrefix
        let matches = pattern.firstMatch(in: subject, range: NSRange(subject.startIndex..., in: subject)) != nil
        return matches ? subject : "\(forward ? "Fwd" : "Re"): \(subject)"
    }

    static func quote(_ text: String) -> String {
        var trimmed = text
        while let last = trimmed.last, last.isWhitespace { trimmed.removeLast() }
        return trimmed.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix(">") ? ">\($0)" : "> \($0)" }
            .joined(separator: "\n")
    }

    static func make(mode: ComposeMode, email: EmailSummary, ownAddresses: [String], formattedDate: String) -> ComposePrefill {
        let subject = email.subject ?? ""
        if mode == .forward {
            let header = [
                "---------- Forwarded message ----------",
                "From: \(email.from.map(Addresses.format).joined(separator: ", "))",
                "Date: \(formattedDate)",
                "Subject: \(subject)",
                "To: \(email.to.map(Addresses.format).joined(separator: ", "))",
            ].joined(separator: "\n")
            return ComposePrefill(to: [], cc: [], subject: prefixed(subject, forward: true), attribution: header)
        }
        let sender = email.from
        let sentByUser = !sender.isEmpty && Addresses.without(sender, ownAddresses).isEmpty
        let recipients = sentByUser ? Addresses.without(email.to, ownAddresses) : sender
        let to = mode == .replyAll ? Addresses.without(recipients + email.to, ownAddresses) : recipients
        let cc = mode == .replyAll ? Addresses.without(email.cc, ownAddresses + to.map(\.email)) : []
        let author = Addresses.displayName(sender.first)
        return ComposePrefill(
            to: to.isEmpty ? sender : to,
            cc: cc,
            subject: prefixed(subject, forward: false),
            attribution: "On \(formattedDate), \(author) wrote:"
        )
    }

    /// The plain text part: what the user wrote, then the original quoted (reply) or verbatim (forward).
    static func bodyText(mode: ComposeMode, written: String, attribution: String, original: String) -> String {
        switch mode {
        case .new: written
        case .forward: "\(written)\n\n\(attribution)\n\n\(original)"
        case .reply, .replyAll: "\(written)\n\n\(attribution)\n\(quote(original))"
        }
    }

    /// The HTML part, which keeps the formatting of the original like the mobile app does.
    static func bodyHTML(mode: ComposeMode, written: String, attribution: String, originalHTML: String) -> String {
        let mine = "<div>\(HTML.linked(written))</div>"
        switch mode {
        case .new:
            return mine
        case .forward:
            return "\(mine)<br><div>\(HTML.fromText(attribution))</div><br>\(originalHTML)"
        case .reply, .replyAll:
            return """
            \(mine)<br><div>\(HTML.fromText(attribution))</div>\
            <blockquote type="cite" style="margin:0 0 0 .8ex;border-left:2px solid #c4c4c4;padding-left:1ex">\(originalHTML)</blockquote>
            """
        }
    }
}
