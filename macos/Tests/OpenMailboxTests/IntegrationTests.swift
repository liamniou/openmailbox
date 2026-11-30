import Foundation
import MailCore
import SQLite3
import Testing
@testable import OpenMailbox

/// Drives the app model and the real Rust core against the local GreenMail server.
/// Run with: tools/mail-server/mail-server.sh start && scripts/build-core.sh --debug --native --test-ca
///           OPENMAILBOX_TEST_SERVER=1 swift test --filter Integration
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["OPENMAILBOX_TEST_SERVER"] == "1"))
@MainActor
struct IntegrationTests {
    static let profile: Void = {
        setenv("OPENMAILBOX_PROFILE", "integration-tests", 1)
    }()

    private static func alice(password: String = "secret") -> AccountConfig {
        AccountConfig(
            email: "alice@example.com",
            displayName: "Alice",
            username: "alice@example.com",
            smtpUsername: nil,
            imap: ServerEndpoint(host: "localhost", port: 3993, security: .tls),
            smtp: ServerEndpoint(host: "localhost", port: 3465, security: .tls)
        )
    }

    /// Polls until `check` returns a value, as the engine syncs in the background.
    private func eventually<T>(_ what: String, timeout: Double = 40, _ check: () async throws -> T?) async throws -> T {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = try await check() { return value }
            try await Task.sleep(for: .milliseconds(300))
        }
        Issue.record("Timed out waiting for \(what)")
        throw CancellationError()
    }

    private func inbox(_ model: MailModel) async throws -> [ThreadSummary] {
        try await model.threads(.unified, filter: .none, category: nil, cursor: nil, limit: 200).threads
    }

    /// Whether the core has the message's body in its database, read directly so as not to fetch it.
    private func storedBody(_ emailId: String) -> Bool {
        var db: OpaquePointer?
        let path = AppInfo.dataDirectory.appendingPathComponent("mail.db").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM email_body WHERE email_id = ?1", -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(emailId) ?? -1)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    @Test func readMoveUndoSearchAndSend() async throws {
        _ = Self.profile
        try? FileManager.default.removeItem(at: AppInfo.dataDirectory)
        let model = MailModel()
        await model.boot()
        #expect(model.startupError == nil)
        #expect(model.accounts.isEmpty)

        // A wrong password is reported as such, not as a server problem.
        await #expect(throws: CoreError.Auth) {
            _ = try await model.addAccount(Self.alice(), password: "wrong")
        }

        let account = try await model.addAccount(Self.alice(), password: "secret")
        #expect(model.accounts.map(\.email) == ["alice@example.com"])
        #expect(Keychain.read(account.id) == "secret")

        let inboxes = try await eventually("the inbox") { model.inboxes.isEmpty ? nil : model.inboxes }
        #expect(inboxes.count == 1)
        #expect(model.mailboxes.contains { $0.role == .trash })
        let threads = try await eventually("messages") { let list = try await inbox(model); return list.count > 10 ? list : nil }

        // Categories split the inbox; together with "all" nothing is lost.
        var categorized = 0
        for filter in InboxFilter.categories {
            categorized += try await model.threads(.unified, filter: .none, category: filter.category, cursor: nil, limit: 500).threads.count
        }
        #expect(categorized == threads.count)

        // Reading a conversation.
        let thread = threads[0]
        let emails = try await model.threadEmails(thread.ref)
        #expect(!emails.isEmpty)
        let body = try await model.body(emails.last!.id)
        #expect(!(body.html ?? body.text).isEmpty)

        // Flags apply locally at once.
        model.setFlagged([thread.ref], true)
        _ = try await eventually("the flag") { try await inbox(model).first { $0.key == thread.key && $0.isFlagged } }
        model.setRead([thread.ref], false)
        _ = try await eventually("unread") { try await inbox(model).first { $0.key == thread.key && $0.unreadCount > 0 } }
        model.setRead([thread.ref], true)
        _ = try await eventually("read") { try await inbox(model).first { $0.key == thread.key && $0.unreadCount == 0 } }

        // Moving to the trash, then undoing it.
        await model.move([thread.ref], to: .trash, label: "Delete", undoManager: nil)
        #expect(model.undo != nil)
        _ = try await eventually("the move") { try await inbox(model).contains { $0.key == thread.key } ? nil : true }
        await model.performUndo()
        #expect(model.undo == nil)
        _ = try await eventually("the undo") { try await inbox(model).first { $0.key == thread.key } }

        // Full-text search, everywhere and in one mailbox.
        let word = try #require(thread.latest.subject?.split(separator: " ").first { $0.count > 3 }.map(String.init))
        let hits = try await model.search(word, mailboxIds: [])
        #expect(hits.contains { $0.email.threadId == thread.threadId })
        let scoped = try await model.search(word, mailboxIds: [inboxes[0].id])
        #expect(scoped.allSatisfy { $0.mailboxId == inboxes[0].id })

        // Sending: alice writes to herself (and Bob), the message comes back in her inbox.
        let subject = "Integration \(UUID().uuidString.prefix(8))"
        let text = "Hello from the Mac app"
        try await model.send(Draft(
            accountId: account.id,
            to: [Address(name: "Alice", email: "alice@example.com")],
            cc: [Address(name: "Bob", email: "bob@example.com")], bcc: [],
            subject: subject,
            bodyText: text,
            bodyHtml: Prefill.bodyHTML(mode: .new, written: text, attribution: "", originalHTML: ""),
            inReplyToEmailId: nil,
            draftEmailId: nil,
            attachments: [],
            from: nil,
            calendar: nil
        ))
        let received = try await eventually("the sent message", timeout: 60) { () -> ThreadSummary? in
            model.syncNow()
            return try await inbox(model).first { $0.latest.subject == subject }
        }
        // New mail is downloaded in the background, before anyone opens it.
        _ = try await eventually("the new message to be prefetched") { storedBody(received.latest.id) ? true : nil }
        let sentBody = try await model.body(received.latest.id)
        #expect(sentBody.text.contains(text))
        // People written to are suggested; one's own addresses never are.
        #expect(await model.suggestAddresses("bob").contains { $0.email == "bob@example.com" })
        #expect(await !model.suggestAddresses("alic").contains { $0.email == "alice@example.com" })

        // Blocking a sender sends the mail from them already here to Trash.
        let current = try await inbox(model)
        let blocked = try #require(current.compactMap { $0.latest.from.first?.email }.first { model.canBlock($0) })
        await model.block(blocked, hiding: [])
        #expect(model.isBlocked(blocked.uppercased()))
        _ = try await eventually("the blocked sender's mail to leave the inbox") {
            try await inbox(model).contains { BlockedSenders.isFrom($0.latest, [BlockedSenders.normalize(blocked)]) } ? nil : true
        }
        model.unblock(blocked)
        #expect(!model.isBlocked(blocked))

        try await model.remove(account.id)
        #expect(model.accounts.isEmpty)
        #expect(Keychain.read(account.id) == nil)
    }
}
