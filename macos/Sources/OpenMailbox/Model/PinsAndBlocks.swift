import Foundation
import MailCore

/// Conversations pinned to the top of the lists. Pins are kept on this Mac only, by thread id, so
/// a conversation stays pinned in every list it shows in.
enum Pins {
    /// Pinned conversations first, each group in its original order.
    static func pinnedFirst(_ threads: [ThreadSummary], pinned: Set<String>) -> [ThreadSummary] {
        guard !pinned.isEmpty else { return threads }
        return threads.filter { pinned.contains($0.threadId) } + threads.filter { !pinned.contains($0.threadId) }
    }
}

/// Senders whose mail goes to Trash. The list is kept on this Mac only.
enum BlockedSenders {
    static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isFrom(_ email: EmailSummary, _ blocked: Set<String>) -> Bool {
        email.from.contains { blocked.contains(normalize($0.email)) }
    }
}
