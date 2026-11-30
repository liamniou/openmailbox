import Foundation
import MailCore
import Testing
@testable import OpenMailbox

/// The core calls the listener from its own thread, many times in a row; the model must apply the
/// events in that order, or a "syncing" overtaking the final "idle" leaves the spinner on forever.
@Suite @MainActor
struct EventOrderTests {
    @Test func appliesEventsInTheOrderTheCoreSentThem() async throws {
        let model = MailModel()
        let bridge = model.eventBridge
        let rounds = 2000
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Thread {
                for round in 0..<rounds {
                    bridge.onEvent(event: .syncState(accountId: "a", status: .syncing))
                    bridge.onEvent(event: .syncState(accountId: "a", status: .idle(lastSyncedAt: Double(round))))
                }
                done.resume()
            }.start()
        }
        let deadline = Date().addingTimeInterval(10)
        while model.syncStatus["a"] != .idle(lastSyncedAt: Double(rounds - 1)), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.syncStatus["a"] == .idle(lastSyncedAt: Double(rounds - 1)))
        // Nothing still in flight may change it afterwards.
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.syncStatus["a"] == .idle(lastSyncedAt: Double(rounds - 1)))
    }

    @Test func keepsRefreshingWhileChangesKeepComing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = MailModel()
        await model.boot(dataDirectory: directory)
        let start = model.revision
        // A first sync reports changes every few tens of milliseconds for minutes.
        for _ in 0..<40 {
            model.eventBridge.onEvent(event: .mailboxesChanged(mailboxIds: ["1"]))
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(model.revision - start >= 3)
    }
}
