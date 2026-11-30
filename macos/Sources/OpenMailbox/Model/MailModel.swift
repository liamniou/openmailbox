import AppKit
import MailCore
import Observation
import OSLog
import SwiftUI

let eventLog = Logger(subsystem: "io.github.openmailbox.macos", category: "events")

struct ThreadRef: Hashable, Codable {
    let mailboxId: String
    let threadId: String
    let accountId: String

    var key: String { "\(mailboxId):\(threadId)" }
}

extension ThreadSummary: Identifiable {
    public var id: String { key }
    var ref: ThreadRef { ThreadRef(mailboxId: mailboxId, threadId: threadId, accountId: accountId) }
}

extension EmailSummary: Identifiable {}
extension Account: Identifiable {}
extension Mailbox: Identifiable {}

enum SidebarItem: Hashable, Codable {
    case unified
    case mailbox(String)
}

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct UndoEntry: Identifiable {
    let id = UUID()
    let label: String
    let keys: Set<String>
    let moves: [(relocation: Relocation, sourceMailboxId: String)]
}

/// Receives the core's events on its thread and queues them, in order, for the model.
/// One task per event would not do: tasks are not guaranteed to run in the order they were
/// created, and a "syncing" overtaking the final "idle" would leave the spinner on for good.
final class CoreEventBridge: EventListener, @unchecked Sendable {
    let events: AsyncStream<CoreEvent>
    private let continuation: AsyncStream<CoreEvent>.Continuation

    init() {
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    func onEvent(event: CoreEvent) {
        eventLog.debug("received \(event.logDescription, privacy: .public)")
        continuation.yield(event)
    }
}

extension CoreEvent {
    /// Kinds, account ids and statuses only: nothing from the mail itself.
    var logDescription: String {
        switch self {
        case let .mailboxesChanged(ids): "mailboxesChanged \(ids.count)"
        case .accountsChanged: "accountsChanged"
        case let .syncState(accountId, status): "syncState \(accountId) \(status.logDescription)"
        case let .authRequired(accountId): "authRequired \(accountId)"
        case let .opFailed(accountId, _): "opFailed \(accountId)"
        case let .secretChanged(accountId, _): "secretChanged \(accountId)"
        }
    }
}

extension SyncStatus {
    var logDescription: String {
        switch self {
        case .idle: "idle"
        case .syncing: "syncing"
        case let .failed(kind, _): "failed \(kind)"
        case .offline: "offline"
        }
    }
}

/// The app's single view of the Rust core. Like the mobile app it never reads the database itself:
/// it asks the core and refreshes when the core reports a change.
@MainActor @Observable
final class MailModel {
    static let undoSeconds = 5.0

    private(set) var core: MailCore?
    private(set) var startupError: String?
    private(set) var accounts: [Account] = []
    private(set) var mailboxes: [Mailbox] = []
    private(set) var syncStatus: [String: SyncStatus] = [:]
    private(set) var authRequired: Set<String> = []
    /// Bumped whenever messages may have changed, so that lists and readers reload.
    private(set) var revision = 0
    /// Threads just moved away, hidden until the lists reload without them.
    private(set) var hiddenKeys: Set<String> = []
    private(set) var undo: UndoEntry?
    /// Pinned conversations, by thread id.
    private(set) var pinnedThreadIds = Set(UserDefaults.standard.stringArray(forKey: Preferences.pinnedThreads) ?? []) {
        didSet { UserDefaults.standard.set(pinnedThreadIds.sorted(), forKey: Preferences.pinnedThreads) }
    }
    /// Blocked senders, lowercased.
    private(set) var blockedSenders = Set(UserDefaults.standard.stringArray(forKey: Preferences.blockedSenders) ?? []) {
        didSet { UserDefaults.standard.set(blockedSenders.sorted(), forKey: Preferences.blockedSenders) }
    }
    /// Accounts whose mail stays out of All Inboxes; their own folders still show it.
    private(set) var hiddenAccountIds = Set(UserDefaults.standard.stringArray(forKey: Preferences.hiddenAccounts) ?? []) {
        didSet { UserDefaults.standard.set(hiddenAccountIds.sorted(), forKey: Preferences.hiddenAccounts) }
    }
    /// The order of the accounts chosen in Settings, by id; the core lists them as they were added.
    @ObservationIgnored private var accountOrder = UserDefaults.standard.stringArray(forKey: Preferences.accountOrder) ?? [] {
        didSet { UserDefaults.standard.set(accountOrder, forKey: Preferences.accountOrder) }
    }
    var alert: AlertMessage?
    /// A thread to show, from a notification.
    var pendingOpen: ThreadRef?

    @ObservationIgnored var openWindow: OpenWindowAction? {
        didSet { flushPendingCompose() }
    }
    @ObservationIgnored private var pendingCompose: [ComposeRequest] = []
    @ObservationIgnored var onContentChanged: (() -> Void)?
    @ObservationIgnored let eventBridge = CoreEventBridge()
    @ObservationIgnored lazy var prefetcher = BodyPrefetcher(model: self)
    @ObservationIgnored private var bodies: [String: RenderedBody] = [:]
    @ObservationIgnored private var refreshScheduled = false
    @ObservationIgnored private var refreshAccounts = false
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    @ObservationIgnored private var blockSweepScheduled = false
    /// Mail from blocked senders already sent to Trash, so a failed move is not retried on every refresh.
    @ObservationIgnored private var sweptEmailIds: Set<String> = []

    init() {
        let events = eventBridge.events
        Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event)
            }
        }
    }

    // MARK: Lifecycle

    func boot(dataDirectory: URL = AppInfo.dataDirectory) async {
        guard core == nil, startupError == nil else { return }
        do {
            let core = try MailCore.open(dataDirectory: dataDirectory.path)
            self.core = core
            core.subscribe(listener: eventBridge)
            accounts = try await Self.ordered(core.listAccounts(), by: accountOrder)
            mailboxes = try await core.listMailboxes(accountId: nil)
            for account in accounts {
                let id = account.id
                if let secret = await Task.detached(operation: { Keychain.read(id) }).value {
                    core.unlockAccount(accountId: id, secret: secret)
                } else {
                    authRequired.insert(id)
                }
            }
            // A desktop client keeps syncing (IDLE and periodic checks) for as long as it runs.
            core.onForeground()
            updateDockBadge()
        } catch {
            startupError = CoreErrors.describe(error)
        }
    }

    func handle(_ event: CoreEvent) {
        eventLog.debug("applied \(event.logDescription, privacy: .public)")
        switch event {
        case .mailboxesChanged:
            scheduleRefresh(accounts: false)
        case .accountsChanged:
            scheduleRefresh(accounts: true)
        case let .syncState(accountId, status):
            syncStatus[accountId] = status
            switch status {
            case .idle: authRequired.remove(accountId)
            case .failed(.auth, _): authRequired.insert(accountId)
            default: break
            }
        case let .authRequired(accountId):
            authRequired.insert(accountId)
        case let .opFailed(_, message):
            alert = AlertMessage(title: "An action could not be completed", message: message)
        case let .secretChanged(accountId, secret):
            // The core renewed the account's secret (an OAuth token): the next launch needs the new one.
            try? Keychain.save(secret, for: accountId)
        }
    }

    /// At most one refresh every 150 ms. A debounce would put it off for as long as a long first
    /// sync keeps reporting changes.
    private func scheduleRefresh(accounts reloadAccounts: Bool) {
        refreshAccounts = refreshAccounts || reloadAccounts
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            refreshScheduled = false
            let accounts = refreshAccounts
            refreshAccounts = false
            await refresh(accounts: accounts)
        }
    }

    func refresh(accounts reloadAccounts: Bool = true) async {
        guard let core else { return }
        if reloadAccounts, let list = try? await core.listAccounts() { accounts = Self.ordered(list, by: accountOrder) }
        if let list = try? await core.listMailboxes(accountId: nil) { mailboxes = list }
        revision += 1
        updateDockBadge()
        scheduleBlockSweep()
        prefetcher.mailChanged()
        onContentChanged?()
    }

    func updateDockBadge() {
        let count = UserDefaults.standard.object(forKey: Preferences.dockBadge) as? Bool ?? true ? inboxUnreadCount : 0
        NSApp?.dockTile.badgeLabel = count > 0 ? String(count) : nil
    }

    /// Opens a compose window, or as soon as the main window has provided a way to open one.
    func compose(_ request: ComposeRequest) {
        pendingCompose.append(request)
        flushPendingCompose()
    }

    func flushPendingCompose() {
        guard core != nil, let openWindow else { return }
        for request in pendingCompose { openWindow(id: "compose", value: request) }
        pendingCompose = []
    }

    // MARK: Lookups

    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }
    func mailbox(_ id: String) -> Mailbox? { mailboxes.first { $0.id == id } }
    func mailboxes(of accountId: String) -> [Mailbox] { mailboxes.filter { $0.accountId == accountId } }
    func roles(of accountId: String) -> Set<MailboxRole> { Set(mailboxes(of: accountId).compactMap(\.role)) }
    var inboxes: [Mailbox] { mailboxes.filter { $0.role == .inbox } }
    /// The inboxes All Inboxes shows: those of accounts that are not hidden.
    var visibleInboxes: [Mailbox] { inboxes.filter { !hiddenAccountIds.contains($0.accountId) } }
    var inboxUnreadCount: Int { visibleInboxes.reduce(0) { $0 + Int($1.unreadCount) } }
    var ownAddresses: [String] { accounts.map(\.email) }

    /// The mailboxes a scope covers, for "load older" and searching "this mailbox".
    func mailboxIds(of item: SidebarItem) -> [String] {
        switch item {
        case .unified: visibleInboxes.map(\.id)
        case let .mailbox(id): [id]
        }
    }

    func isHidden(_ accountId: String) -> Bool {
        hiddenAccountIds.contains(accountId)
    }

    func moveAccounts(from source: IndexSet, to destination: Int) {
        var reordered = accounts
        reordered.move(fromOffsets: source, toOffset: destination)
        accountOrder = reordered.map(\.id)
        accounts = reordered
    }

    /// `accounts` in the chosen `order`; accounts not in it yet (just added) go last, as listed.
    nonisolated static func ordered(_ accounts: [Account], by order: [String]) -> [Account] {
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return accounts.enumerated()
            .sorted { (position[$0.element.id] ?? order.count + $0.offset, $0.offset) < (position[$1.element.id] ?? order.count + $1.offset, $1.offset) }
            .map(\.element)
    }

    func setHidden(_ accountId: String, _ hidden: Bool) {
        if hidden { hiddenAccountIds.insert(accountId) } else { hiddenAccountIds.remove(accountId) }
        updateDockBadge()
    }

    /// The account filter for All Inboxes: the accounts `chosen` in the filter menu (all when
    /// empty), less the hidden ones.
    func unifiedAccountIds(_ chosen: [String]) -> [String] {
        Self.unifiedAccountIds(chosen: chosen, all: accounts.map(\.id), hidden: hiddenAccountIds)
    }

    nonisolated static func unifiedAccountIds(chosen: [String], all: [String], hidden: Set<String>) -> [String] {
        guard !hidden.isEmpty else { return chosen }
        let shown = (chosen.isEmpty ? all : chosen).filter { !hidden.contains($0) }
        // An empty filter would mean every account; no account id matches this one.
        return shown.isEmpty ? ["none"] : shown
    }

    func title(of item: SidebarItem) -> String {
        switch item {
        case .unified: return "All Inboxes"
        case let .mailbox(id):
            guard let mailbox = mailbox(id) else { return "Mailbox" }
            let name = MailboxPresentation.name(mailbox)
            return accounts.count > 1 ? "\(name) — \(account(mailbox.accountId)?.displayName ?? "")" : name
        }
    }

    // MARK: Accounts

    func discover(_ email: String) async throws -> ServerConfig {
        try await requireCore().discover(email: email)
    }

    func addAccount(_ config: AccountConfig, password: String) async throws -> Account {
        let core = try requireCore()
        let account = try await core.addAccount(config: config, secret: password, smtpSecret: nil)
        try Keychain.save(password, for: account.id)
        await refresh()
        return account
    }

    func updatePassword(_ accountId: String, password: String) async throws {
        let core = try requireCore()
        guard let account = account(accountId) else { throw CoreError.NotFound }
        let servers = ServerConfig(imap: account.imap, smtp: account.smtp, username: account.username, smtpUsername: account.smtpUsername)
        try await core.updateServers(accountId: accountId, servers: servers, secret: password, smtpSecret: nil)
        try Keychain.save(password, for: accountId)
        core.unlockAccount(accountId: accountId, secret: password)
        authRequired.remove(accountId)
        core.syncNow(accountId: accountId)
    }

    func rename(_ accountId: String, to name: String) async throws {
        try await requireCore().renameAccount(accountId: accountId, displayName: name)
        await refresh()
    }

    func remove(_ accountId: String) async throws {
        try await requireCore().removeAccount(accountId: accountId)
        Keychain.delete(accountId)
        Signatures.set("", for: accountId)
        syncStatus[accountId] = nil
        authRequired.remove(accountId)
        await refresh()
    }

    func syncNow(_ accountId: String? = nil) {
        core?.syncNow(accountId: accountId)
    }

    // MARK: Reading

    func threads(_ item: SidebarItem, filter: ThreadFilter, category: MailCategory?, cursor: String?, limit: UInt32) async throws -> ThreadPage {
        let scope: ThreadScope = switch item {
        case .unified: .unified
        case let .mailbox(id): .mailbox(mailboxId: id)
        }
        return try await requireCore().listThreads(scope: scope, filter: filter, category: category, cursor: cursor, limit: limit)
    }

    func threadEmails(_ ref: ThreadRef) async throws -> [EmailSummary] {
        try await requireCore().threadEmails(threadId: ref.threadId, contextMailboxId: ref.mailboxId)
    }

    func body(_ emailId: String) async throws -> RenderedBody {
        if let body = bodies[emailId] { return body }
        let body = try await requireCore().body(emailId: emailId)
        if bodies.count > 200 { bodies.removeAll() }
        bodies[emailId] = body
        return body
    }

    func search(_ query: String, mailboxIds: [String]) async throws -> [SearchHit] {
        try await requireCore().search(query: query, limit: 100, mailboxIds: mailboxIds)
    }

    func suggestAddresses(_ query: String) async -> [Address] {
        (try? await core?.suggestAddresses(query: query, limit: 6)) ?? []
    }

    func openMailbox(_ id: String) {
        Task { try? await core?.openMailbox(mailboxId: id) }
    }

    func loadOlder(_ item: SidebarItem) {
        for id in mailboxIds(of: item) {
            Task { try? await core?.loadOlder(mailboxId: id) }
        }
    }

    /// Writes an attachment to a fresh temporary directory and returns its file.
    func saveAttachment(emailId: String, index: UInt32) async throws -> URL {
        let directory = AppInfo.temporaryDirectory("attachments")
        let path = try await requireCore().saveAttachment(emailId: emailId, index: index, directory: directory.path)
        return URL(fileURLWithPath: path)
    }

    func unsubscribe(emailId: String) async throws -> UnsubscribeOutcome {
        try await requireCore().unsubscribe(emailId: emailId)
    }

    func send(_ draft: Draft) async throws {
        try await requireCore().send(draft: draft)
    }

    // MARK: Actions

    func setRead(_ refs: [ThreadRef], _ read: Bool) {
        setKeyword(.seen, on: refs, read)
    }

    func setFlagged(_ refs: [ThreadRef], _ flagged: Bool) {
        setKeyword(.flagged, on: refs, flagged)
    }

    func setRead(emailIds: [String], _ read: Bool) {
        Task { await report { try await self.requireCore().setKeywords(emailIds: emailIds, add: read ? [.seen] : [], remove: read ? [] : [.seen]) } }
    }

    func setFlagged(emailIds: [String], _ flagged: Bool) {
        Task { await report { try await self.requireCore().setKeywords(emailIds: emailIds, add: flagged ? [.flagged] : [], remove: flagged ? [] : [.flagged]) } }
    }

    private func setKeyword(_ keyword: Keyword, on refs: [ThreadRef], _ value: Bool) {
        Task {
            await report {
                let core = try self.requireCore()
                for ref in refs {
                    try await core.setThreadKeywords(mailboxId: ref.mailboxId, threadId: ref.threadId, add: value ? [keyword] : [], remove: value ? [] : [keyword])
                }
            }
        }
    }

    func categorize(sender: String, as category: MailCategory) {
        Task { await report { try await self.requireCore().setSenderCategory(sender: sender, category: category) } }
    }

    /// Moves threads at once in the lists; the server follows after the undo delay.
    func move(_ refs: [ThreadRef], to destination: Destination, label: String, undoManager: UndoManager?) async {
        guard let core else { return }
        hiddenKeys.formUnion(refs.map(\.key))
        var moves: [(Relocation, String)] = []
        var failure: Error?
        for ref in refs {
            do {
                let relocation = try await core.moveThread(mailboxId: ref.mailboxId, threadId: ref.threadId, destination: destination, holdMs: UInt32(Self.undoSeconds * 1000))
                moves.append((relocation, ref.mailboxId))
            } catch {
                failure = error
            }
        }
        let undoable = moves.filter { $0.0.targetMailboxId != nil && !$0.0.emailIds.isEmpty }
        if !undoable.isEmpty { offerUndo(UndoEntry(label: label, keys: Set(refs.map(\.key)), moves: undoable), undoManager: undoManager) }
        if let failure {
            hiddenKeys.subtract(refs.map(\.key))
            alert = AlertMessage(title: "Could not move the messages", message: CoreErrors.describe(failure))
        }
        Task {
            try? await Task.sleep(for: .seconds(Self.undoSeconds + 1))
            self.hiddenKeys.subtract(refs.map(\.key))
        }
    }

    func deleteForever(_ refs: [ThreadRef]) async {
        guard let core else { return }
        hiddenKeys.formUnion(refs.map(\.key))
        await report {
            for ref in refs {
                _ = try await core.moveThread(mailboxId: ref.mailboxId, threadId: ref.threadId, destination: .trash, holdMs: 0)
            }
        }
        hiddenKeys.subtract(refs.map(\.key))
    }

    private func offerUndo(_ entry: UndoEntry, undoManager: UndoManager?) {
        undo = entry
        if let undoManager {
            undoManager.registerUndo(withTarget: self) { model in
                Task { @MainActor in await model.performUndo(entry.id) }
            }
            undoManager.setActionName(entry.label)
        }
        undoTask?.cancel()
        undoTask = Task {
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard !Task.isCancelled, self.undo?.id == entry.id else { return }
            self.undo = nil
            undoManager?.removeAllActions(withTarget: self)
        }
    }

    func performUndo(_ id: UUID? = nil) async {
        guard let entry = undo, id == nil || entry.id == id, let core else { return }
        undo = nil
        undoTask?.cancel()
        hiddenKeys.subtract(entry.keys)
        for (relocation, source) in entry.moves {
            guard let target = relocation.targetMailboxId else { continue }
            await report {
                _ = try await core.moveEmails(emailIds: relocation.emailIds, fromMailboxId: target, destination: .mailbox(mailboxId: source), holdMs: 0)
            }
        }
    }

    func dismissUndo() {
        undo = nil
    }

    // MARK: Pins

    func isPinned(_ ref: ThreadRef) -> Bool {
        pinnedThreadIds.contains(ref.threadId)
    }

    func setPinned(_ refs: [ThreadRef], _ pinned: Bool) {
        let ids = refs.map(\.threadId)
        if pinned { pinnedThreadIds.formUnion(ids) } else { pinnedThreadIds.subtract(ids) }
    }

    func pinnedFirst(_ threads: [ThreadSummary]) -> [ThreadSummary] {
        Pins.pinnedFirst(threads, pinned: pinnedThreadIds)
    }

    // MARK: Blocked senders

    func isBlocked(_ sender: String?) -> Bool {
        guard let sender else { return false }
        return blockedSenders.contains(BlockedSenders.normalize(sender))
    }

    /// Whether the app offers to block `sender`: not one of the user's own addresses.
    func canBlock(_ sender: String?) -> Bool {
        guard let sender = sender.map(BlockedSenders.normalize), !sender.isEmpty else { return false }
        return !ownAddresses.map(BlockedSenders.normalize).contains(sender)
    }

    /// Blocks `sender` and moves the mail from them that is already here to Trash. `refs`, the
    /// conversations listed as theirs, leave the lists at once.
    func block(_ sender: String, hiding refs: [ThreadRef]) async {
        let sender = BlockedSenders.normalize(sender)
        guard canBlock(sender) else { return }
        blockedSenders.insert(sender)
        let keys = Set(refs.map(\.key))
        hiddenKeys.formUnion(keys)
        await report {
            let hits = try await self.requireCore().search(query: sender, limit: 5000, mailboxIds: [])
            let mail = hits.filter { BlockedSenders.isFrom($0.email, [sender]) }
            try await self.moveToTrash(mail.map { ($0.email.id, $0.mailboxId) })
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            self.hiddenKeys.subtract(keys)
        }
    }

    /// Stops sending `sender`'s new mail to Trash. What is already there stays there.
    func unblock(_ sender: String) {
        blockedSenders.remove(BlockedSenders.normalize(sender))
    }

    private func scheduleBlockSweep() {
        guard !blockedSenders.isEmpty, !blockSweepScheduled else { return }
        blockSweepScheduled = true
        Task {
            await sweepBlockedSenders()
            blockSweepScheduled = false
        }
    }

    /// Sends new mail from blocked senders to Trash. It looks at the latest conversations in the
    /// inboxes, as new mail lands at the top of them.
    func sweepBlockedSenders() async {
        guard let core, !blockedSenders.isEmpty else { return }
        guard let page = try? await core.listThreads(scope: .unified, filter: .none, category: nil, cursor: nil, limit: 50) else { return }
        var found: [(id: String, mailboxId: String)] = []
        for thread in page.threads where BlockedSenders.isFrom(thread.latest, blockedSenders) {
            guard let emails = try? await core.threadEmails(threadId: thread.threadId, contextMailboxId: thread.mailboxId) else { continue }
            found += emails
                .filter { BlockedSenders.isFrom($0, blockedSenders) && !sweptEmailIds.contains($0.id) }
                .map { ($0.id, thread.mailboxId) }
        }
        guard !found.isEmpty else { return }
        sweptEmailIds.formUnion(found.map(\.id))
        do {
            try await moveToTrash(found)
        } catch {
            eventLog.error("could not move mail from a blocked sender to Trash: \(CoreErrors.describe(error), privacy: .public)")
        }
    }

    private func moveToTrash(_ emails: [(id: String, mailboxId: String)]) async throws {
        let core = try requireCore()
        let outsideTrash = emails.filter { mailbox($0.mailboxId)?.role != .trash }
        for (mailboxId, group) in Dictionary(grouping: outsideTrash, by: \.mailboxId) {
            _ = try await core.moveEmails(emailIds: group.map(\.id), fromMailboxId: mailboxId, destination: .trash, holdMs: 0)
        }
    }

    // MARK: Helpers

    func requireCore() throws -> MailCore {
        guard let core else { throw CoreError.Storage(message: "The mail engine is not running") }
        return core
    }

    private func report(_ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            alert = AlertMessage(title: "Something went wrong", message: CoreErrors.describe(error))
        }
    }
}

enum CoreErrors {
    static func describe(_ error: Error) -> String {
        guard let error = error as? CoreError else { return error.localizedDescription }
        switch error {
        case .Auth: return "The server rejected the user name or password. Some providers require an app password."
        case let .Network(message): return "Could not reach the server: \(message)"
        case let .Server(message): return "The server refused: \(message)"
        case let .Storage(message): return "Local storage error: \(message)"
        case .NotFound: return "This message no longer exists."
        case let .InvalidInput(message): return "Invalid input: \(message)"
        case .Cancelled: return "The sign-in was cancelled."
        case .AccountExists: return "This account is already set up."
        }
    }
}
