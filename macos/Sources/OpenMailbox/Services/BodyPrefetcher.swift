import Foundation
import MailCore
import OSLog

private let prefetchLog = Logger(subsystem: "io.github.openmailbox.macos", category: "prefetch")

/// Downloads, in the background, the messages a conversation opens on (its latest message and
/// the unread ones), so opening them does not wait for the server: first the newest conversations
/// in the inboxes, whatever is on screen, so new mail is ready as it arrives; then the top of the
/// list being shown. The core keeps downloaded bodies in its database; fetching uses BODY.PEEK,
/// so nothing is marked as read.
@MainActor
final class BodyPrefetcher {
    static let conversations = 30
    static let inboxConversations = 20

    private weak var model: MailModel?
    private var task: Task<Void, Never>?
    private var visible: [ThreadSummary] = []
    private var fetched: Set<String> = []
    /// The download under way, which a restart must not request a second time.
    private var inFlight: String?

    init(model: MailModel) {
        self.model = model
    }

    private var enabled: Bool {
        UserDefaults.standard.object(forKey: Preferences.prefetchBodies) as? Bool ?? true
    }

    /// The list on screen changed.
    func prefetch(_ threads: [ThreadSummary]) {
        visible = Array(threads.prefix(Self.conversations))
        restart()
    }

    /// The core reported a change, such as new mail.
    func mailChanged() {
        restart()
    }

    /// Starts over. One message at a time, so a message the user opens waits behind at most one
    /// prefetch on the account's connection.
    private func restart() {
        task?.cancel()
        guard enabled, let model, let core = model.core else { return }
        let visible = visible
        task = Task {
            let inbox = (try? await model.threads(.unified, filter: .none, category: nil, cursor: nil, limit: UInt32(Self.inboxConversations)))?.threads ?? []
            var seen: Set<String> = []
            let threads = (inbox + visible).filter { seen.insert($0.key).inserted }
            for thread in threads where !model.isBlocked(thread.latest.from.first?.email) {
                var emailIds = [thread.latest.id]
                if thread.unreadCount > 1, let emails = try? await model.threadEmails(thread.ref) {
                    emailIds += emails.filter { !$0.isSeen }.map(\.id)
                }
                for id in emailIds where !fetched.contains(id) && inFlight != id {
                    guard !Task.isCancelled else { return }
                    inFlight = id
                    defer { if inFlight == id { inFlight = nil } }
                    do {
                        let body = try await core.body(emailId: id)
                        fetched.insert(id)
                        if body.hasRemoteContent, let html = body.html,
                           UserDefaults.standard.bool(forKey: Preferences.allowRemoteImages) {
                            await ImageStore.shared.prefetch(RemoteImages.urls(in: html))
                        }
                    } catch CoreError.NotFound {
                        fetched.insert(id)
                    } catch {
                        // Offline or the server refused: try again on the next change.
                        prefetchLog.debug("stopped: \(CoreErrors.describe(error), privacy: .public)")
                        return
                    }
                }
            }
        }
    }
}
