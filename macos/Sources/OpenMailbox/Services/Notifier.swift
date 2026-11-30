import AppKit
import MailCore
import UserNotifications

/// New mail notifications. Without a push server the mobile app polls in the background; on the
/// Mac the engine stays connected (IDLE), so this only looks for unread inbox mail newer than the
/// last notified one whenever the core reports a change, and notifies while the app is not active.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private static let watermarkKey = "notifiedUntil"
    private weak var model: MailModel?
    private var checkTask: Task<Void, Never>?

    private var enabled: Bool {
        AppInfo.isBundled && (UserDefaults.standard.object(forKey: Preferences.notifications) as? Bool ?? true)
    }

    private var watermark: Double {
        get { UserDefaults.standard.double(forKey: Self.watermarkKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.watermarkKey) }
    }

    func start(_ model: MailModel) {
        self.model = model
        if watermark == 0 { watermark = Date().timeIntervalSince1970 * 1000 }
        model.onContentChanged = { [weak self] in self?.scheduleCheck() }
        guard AppInfo.isBundled else { return }
        UNUserNotificationCenter.current().delegate = self
        if enabled { requestAuthorization() }
    }

    func requestAuthorization() {
        guard AppInfo.isBundled else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func scheduleCheck() {
        checkTask?.cancel()
        checkTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await check()
        }
    }

    private func check() async {
        guard let model else { return }
        var filter = ThreadFilter.none
        filter.unread = true
        guard let page = try? await model.threads(.unified, filter: filter, category: nil, cursor: nil, limit: 20) else { return }
        let fresh = page.threads.filter { $0.lastReceivedAt > watermark }
        guard let newest = fresh.map(\.lastReceivedAt).max() else { return }
        watermark = newest
        guard enabled, !NSApp.isActive else { return }
        for thread in fresh.filter({ !BlockedSenders.isFrom($0.latest, model.blockedSenders) }).prefix(5) {
            post(thread, model: model)
        }
    }

    private func post(_ thread: ThreadSummary, model: MailModel) {
        let content = UNMutableNotificationContent()
        content.title = Addresses.displayName(thread.latest.from.first)
        content.subtitle = thread.latest.subject ?? ""
        content.body = thread.latest.preview ?? ""
        content.sound = .default
        content.threadIdentifier = thread.key
        if model.accounts.count > 1, let account = model.account(thread.accountId) {
            content.subtitle = [account.displayName, content.subtitle].filter { !$0.isEmpty }.joined(separator: " — ")
        }
        content.userInfo = ["mailboxId": thread.mailboxId, "threadId": thread.threadId, "accountId": thread.accountId]
        let request = UNNotificationRequest(identifier: thread.latest.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let mailboxId = info["mailboxId"] as? String, let threadId = info["threadId"] as? String,
              let accountId = info["accountId"] as? String else { return }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            model?.pendingOpen = ThreadRef(mailboxId: mailboxId, threadId: threadId, accountId: accountId)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}
