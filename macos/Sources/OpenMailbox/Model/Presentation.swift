import Foundation
import MailCore

enum Preferences {
    static let allowRemoteImages = "allowRemoteImages"
    static let contactPictures = "contactPictures"
    static let markReadOnOpen = "markReadOnOpen"
    static let notifications = "notifications"
    static let dockBadge = "dockBadge"
    static let inboxFilter = "inboxFilter"
    static let showAvatarsInList = "showAvatarsInList"
    static let pinnedThreads = "pinnedThreads"
    static let blockedSenders = "blockedSenders"
    static let prefetchBodies = "prefetchBodies"
    static let hiddenAccounts = "hiddenAccounts"
    static let accountOrder = "accountOrder"
}

/// A signature per account, appended to new messages and replies.
enum Signatures {
    private static func key(_ accountId: String) -> String { "signature.\(accountId)" }

    static func get(_ accountId: String) -> String {
        UserDefaults.standard.string(forKey: key(accountId)) ?? ""
    }

    static func set(_ signature: String, for accountId: String) {
        if signature.isEmpty {
            UserDefaults.standard.removeObject(forKey: key(accountId))
        } else {
            UserDefaults.standard.set(signature, forKey: key(accountId))
        }
    }

    /// The signature as it opens in the editor, after the usual "-- " separator.
    static func block(_ accountId: String) -> String {
        let signature = get(accountId).trimmingCharacters(in: .whitespacesAndNewlines)
        return signature.isEmpty ? "" : "\n\n-- \n\(signature)"
    }
}

/// The inbox views: one category, or every message.
enum InboxFilter: String, CaseIterable, Identifiable {
    case primary, transactions, updates, promotions, all

    var id: String { rawValue }

    var category: MailCategory? {
        switch self {
        case .primary: .primary
        case .transactions: .transactions
        case .updates: .updates
        case .promotions: .promotions
        case .all: nil
        }
    }

    var title: String {
        switch self {
        case .primary: "Primary"
        case .transactions: "Transactions"
        case .updates: "Updates"
        case .promotions: "Promotions"
        case .all: "All Mail"
        }
    }

    var symbol: String {
        switch self {
        case .primary: "person.fill"
        case .transactions: "cart.fill"
        case .updates: "text.bubble.fill"
        case .promotions: "megaphone.fill"
        case .all: "tray.fill"
        }
    }

    static let categories: [InboxFilter] = [.primary, .transactions, .updates, .promotions]

    init(_ category: MailCategory) {
        switch category {
        case .primary: self = .primary
        case .transactions: self = .transactions
        case .updates: self = .updates
        case .promotions: self = .promotions
        }
    }
}

enum MailboxPresentation {
    static func name(_ mailbox: Mailbox) -> String {
        guard let role = mailbox.role else { return mailbox.name }
        return switch role {
        case .inbox: "Inbox"
        case .sent: "Sent"
        case .drafts: "Drafts"
        case .trash: "Trash"
        case .junk: "Junk"
        case .archive: "Archive"
        case .all: "All Mail"
        case .flagged: "Flagged"
        }
    }

    static func symbol(_ mailbox: Mailbox) -> String {
        guard let role = mailbox.role else { return "folder" }
        return switch role {
        case .inbox: "tray"
        case .sent: "paperplane"
        case .drafts: "doc"
        case .trash: "trash"
        case .junk: "xmark.bin"
        case .archive: "archivebox"
        case .all: "tray.full"
        case .flagged: "flag"
        }
    }

    /// Same rules as mobile: drafts count everything, sent/trash/all mail show nothing.
    static func badge(_ mailbox: Mailbox) -> Int {
        switch mailbox.role {
        case .drafts: Int(mailbox.totalCount)
        case .sent, .trash, .all: 0
        default: Int(mailbox.unreadCount)
        }
    }
}

/// Which actions a thread offers, from the role of its mailbox (src/features/threads/threadActions.ts).
struct ThreadActionContext {
    var role: MailboxRole?
    var accountRoles: Set<MailboxRole>
    var flagged: Bool
    var unread: Bool
    var pinned = false

    var canArchive: Bool {
        ![.trash, .archive, .all, .junk].contains(role) && (accountRoles.contains(.archive) || accountRoles.contains(.all))
    }

    var canMoveToInbox: Bool { [.trash, .archive, .all].contains(role) }
    var canMarkJunk: Bool { ![.junk, .trash, .sent, .drafts].contains(role) && accountRoles.contains(.junk) }
    var isJunk: Bool { role == .junk }
    var canCategorize: Bool { role == .inbox }
    var deletesForGood: Bool { role == .trash || !accountRoles.contains(.trash) }
}

private extension Array where Element == MailboxRole {
    func contains(_ role: MailboxRole?) -> Bool {
        guard let role else { return false }
        return contains(role)
    }
}

/// Opens a compose window; `Codable` so that it can be a window's value.
struct ComposeRequest: Codable, Hashable {
    var id = UUID()
    var mode: ComposeMode = .new
    var accountId: String?
    var thread: ThreadRef?
    var emailId: String?
    var to: String?
    var cc: String?
    var subject: String?
    var body: String?

    /// `mailto:a@b.c?subject=…&cc=…&body=…`
    init?(mailto url: URL) {
        guard url.scheme?.lowercased() == "mailto" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        to = components?.path.removingPercentEncoding
        for item in components?.queryItems ?? [] {
            switch item.name.lowercased() {
            case "subject": subject = item.value
            case "cc": cc = item.value
            case "body": body = item.value
            case "to": to = [to, item.value].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            default: break
            }
        }
    }

    init(mode: ComposeMode = .new, accountId: String? = nil, thread: ThreadRef? = nil, emailId: String? = nil) {
        self.mode = mode
        self.accountId = accountId
        self.thread = thread
        self.emailId = emailId
    }
}
