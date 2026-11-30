import MailCore

/// How the sidebar lays out an account: its standard folders always visible, at one level and in
/// a fixed order (whether the server nests them under "[Gmail]" or "INBOX."), and every other
/// folder or label behind a "More" row, as a tree.
enum SidebarFolders {
    static let roleOrder: [MailboxRole] = [.inbox, .flagged, .drafts, .sent, .archive, .all, .junk, .trash]

    struct Row: Identifiable, Equatable {
        let mailbox: Mailbox
        /// Counts only the ancestors listed under "More".
        let depth: Int
        let isParent: Bool

        var id: String { mailbox.id }
    }

    static func main(_ mailboxes: [Mailbox]) -> [Mailbox] {
        let rank = { (mailbox: Mailbox) in mailbox.role.flatMap(roleOrder.firstIndex(of:)) ?? roleOrder.count }
        return mailboxes.enumerated()
            .filter { $0.element.role != nil && $0.element.selectable }
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    static func more(_ mailboxes: [Mailbox]) -> [Row] {
        let byId = Dictionary(mailboxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let others = mailboxes.filter { $0.role == nil }
        var children: [String: [Mailbox]] = [:]
        for mailbox in others {
            if let parentId = mailbox.parentId { children[parentId, default: []].append(mailbox) }
        }
        // A folder that only groups others, like "[Gmail]", is kept only if it still groups something.
        func worthShowing(_ mailbox: Mailbox) -> Bool {
            mailbox.selectable || children[mailbox.id, default: []].contains(where: worthShowing)
        }
        let kept = others.filter(worthShowing)
        let keptIds = Set(kept.map(\.id))
        func depth(_ mailbox: Mailbox) -> Int {
            var depth = 0
            var parentId = mailbox.parentId
            while let id = parentId, let parent = byId[id] {
                if keptIds.contains(id) { depth += 1 }
                parentId = parent.parentId
            }
            return depth
        }
        return kept.map { mailbox in
            Row(mailbox: mailbox, depth: depth(mailbox), isParent: children[mailbox.id, default: []].contains { keptIds.contains($0.id) })
        }
    }

    /// The rows left once the children of collapsed folders are hidden.
    static func visible(_ rows: [Row], collapsed: Set<String>) -> [Row] {
        let byId = Dictionary(rows.map { ($0.id, $0.mailbox) }, uniquingKeysWith: { first, _ in first })
        func folded(_ mailbox: Mailbox) -> Bool {
            guard let parentId = mailbox.parentId, let parent = byId[parentId] else { return false }
            return collapsed.contains(parentId) || folded(parent)
        }
        return rows.filter { !folded($0.mailbox) }
    }

    /// The unread count "More" shows while it hides its folders.
    static func hiddenBadge(_ rows: [Row]) -> Int {
        rows.reduce(0) { $0 + MailboxPresentation.badge($1.mailbox) }
    }
}
