import MailCore
import SwiftUI

struct MainView: View {
    @Environment(MailModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        Group {
            if let error = model.startupError {
                ContentUnavailableView("The mail engine could not start", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if model.core == nil {
                ProgressView()
            } else if model.accounts.isEmpty {
                WelcomeView()
            } else {
                MailBrowser()
            }
        }
        .onAppear { model.openWindow = openWindow }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message))
        }
    }
}

struct WelcomeView: View {
    @State private var adding = false

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("Welcome to Open Mailbox")
                .font(.largeTitle.weight(.semibold))
            Text("Your mail goes straight between this Mac and your provider's IMAP and SMTP servers.\nThere is no Open Mailbox server in between.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Add an Account…") { adding = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $adding) { AddAccountView() }
    }
}

/// The three columns: mailboxes, threads and the selected conversation.
struct MailBrowser: View {
    @Environment(MailModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    @AppStorage(Preferences.inboxFilter) private var inboxFilter = InboxFilter.primary
    @AppStorage(Preferences.markReadOnOpen) private var markReadOnOpen = true

    @State private var sidebar: SidebarItem? = .unified
    @State private var selection: Set<ThreadRef> = []
    @State private var list = ThreadListModel()
    @State private var filter = ThreadFilter.none
    @State private var searchText = ""
    @State private var searchFocused = false
    @State private var confirmDelete: [ThreadRef] = []
    @State private var confirmBlock: String?
    @State private var movingThreads: [ThreadRef] = []

    private var item: SidebarItem { sidebar ?? .unified }

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 340)
        } content: {
            ThreadListView(
                item: item,
                list: list,
                filter: $filter,
                selection: $selection,
                searchText: $searchText,
                actions: actions
            )
            .navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 600)
        } detail: {
            detail
        }
        .searchable(text: $searchText, isPresented: $searchFocused, placement: .toolbar, prompt: "Search")
        .focusedSceneValue(\.mailCommands, menuCommands)
        .onChange(of: sidebar) {
            selection = []
            searchText = ""
            if case let .mailbox(id)? = sidebar { model.openMailbox(id) }
        }
        .onChange(of: model.pendingOpen) {
            guard let ref = model.pendingOpen else { return }
            model.pendingOpen = nil
            sidebar = .mailbox(ref.mailboxId)
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                selection = [ref]
            }
        }
        .confirmationDialog(
            "Delete \(confirmDelete.count == 1 ? "this conversation" : "\(confirmDelete.count) conversations") permanently?",
            isPresented: Binding(get: { !confirmDelete.isEmpty }, set: { if !$0 { confirmDelete = [] } })
        ) {
            Button("Delete", role: .destructive) {
                let refs = confirmDelete
                selection.subtract(refs)
                Task { await model.deleteForever(refs) }
            }
        } message: {
            Text("This cannot be undone.")
        }
        .confirmationDialog(
            "Block \(confirmBlock ?? "")?",
            isPresented: Binding(get: { confirmBlock != nil }, set: { if !$0 { confirmBlock = nil } })
        ) {
            Button("Block", role: .destructive) {
                if let sender = confirmBlock { block(sender) }
            }
        } message: {
            Text("Their messages move to Trash, now and when new ones arrive. You can unblock them in Settings.")
        }
        .sheet(isPresented: Binding(get: { !movingThreads.isEmpty }, set: { if !$0 { movingThreads = [] } })) {
            MovePicker(accountId: movingThreads.first?.accountId ?? "") { mailbox in
                let refs = movingThreads
                movingThreads = []
                move(refs, to: .mailbox(mailboxId: mailbox.id), label: "Move to \(MailboxPresentation.name(mailbox))")
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if selection.count == 1, let ref = selection.first {
            ThreadView(ref: ref, actions: actions)
                .id(ref)
        } else if selection.count > 1 {
            ContentUnavailableView {
                Label("\(selection.count) conversations selected", systemImage: "rectangle.stack")
            } description: {
                Text("Use the toolbar or the Message menu to act on all of them.")
            }
            .toolbar { ThreadToolbar(refs: Array(selection), actions: actions) }
        } else {
            ContentUnavailableView("No Conversation Selected", systemImage: "envelope")
        }
    }

    // MARK: Actions

    var actions: ThreadActions {
        ThreadActions(
            context: { refs in context(refs) },
            reply: { ref, mode, emailId in reply(ref, mode: mode, emailId: emailId) },
            setRead: { refs, read in model.setRead(refs, read) },
            setFlagged: { refs, flagged in model.setFlagged(refs, flagged) },
            archive: { refs in move(refs, to: .archive, label: "Archive") },
            moveToInbox: { refs in move(refs, to: .inbox, label: "Move to Inbox") },
            junk: { refs in move(refs, to: .junk, label: "Move to Junk") },
            notJunk: { refs in move(refs, to: .inbox, label: "Not Junk") },
            delete: { refs in delete(refs) },
            pickMailbox: { refs in movingThreads = refs },
            move: { refs, mailbox in move(refs, to: .mailbox(mailboxId: mailbox.id), label: "Move to \(MailboxPresentation.name(mailbox))") },
            categorize: { sender, category in model.categorize(sender: sender, as: category) },
            setPinned: { refs, pinned in model.setPinned(refs, pinned) },
            block: { sender in confirmBlock = sender },
            opened: { ref, unread in if unread && markReadOnOpen { model.setRead([ref], true) } }
        )
    }

    private func context(_ refs: [ThreadRef]) -> ThreadActionContext {
        let summaries = refs.compactMap(list.summary(for:))
        let first = refs.first
        return ThreadActionContext(
            role: first.flatMap { model.mailbox($0.mailboxId)?.role },
            accountRoles: first.map { model.roles(of: $0.accountId) } ?? [],
            flagged: !summaries.isEmpty && summaries.allSatisfy(\.isFlagged),
            unread: summaries.contains { $0.unreadCount > 0 },
            pinned: !refs.isEmpty && refs.allSatisfy(model.isPinned)
        )
    }

    private func reply(_ ref: ThreadRef, mode: ComposeMode, emailId: String?) {
        let emailId = emailId ?? list.summary(for: ref)?.latest.id
        openWindow(id: "compose", value: ComposeRequest(mode: mode, accountId: ref.accountId, thread: ref, emailId: emailId))
    }

    private func move(_ refs: [ThreadRef], to destination: Destination, label: String) {
        guard !refs.isEmpty else { return }
        selectNeighbour(of: refs)
        Task { await model.move(refs, to: destination, label: label, undoManager: undoManager) }
    }

    private func delete(_ refs: [ThreadRef]) {
        guard !refs.isEmpty else { return }
        if context(refs).deletesForGood {
            confirmDelete = refs
        } else {
            move(refs, to: .trash, label: "Delete")
        }
    }

    private func block(_ sender: String) {
        let refs = list.threads.filter { BlockedSenders.isFrom($0.latest, [BlockedSenders.normalize(sender)]) }.map(\.ref)
        selectNeighbour(of: refs)
        Task { await model.block(sender, hiding: refs) }
    }

    /// After a move, select the next conversation like Mail does.
    private func selectNeighbour(of refs: [ThreadRef]) {
        let leaving = Set(refs)
        guard selection.count == 1, let current = selection.first, leaving.contains(current) else {
            selection.subtract(refs)
            return
        }
        let keys = model.pinnedFirst(list.threads).map(\.ref).filter { $0 == current || !model.hiddenKeys.contains($0.key) }
        guard let index = keys.firstIndex(of: current) else { return selection = [] }
        let next = keys[(index + 1)...].first { !leaving.contains($0) } ?? keys[..<index].last { !leaving.contains($0) }
        selection = next.map { [$0] } ?? []
    }

    private var menuCommands: MailCommands {
        let refs = Array(selection)
        let context = context(refs)
        return MailCommands(
            hasSelection: !refs.isEmpty,
            canArchive: context.canArchive,
            canJunk: context.canMarkJunk,
            isJunk: context.isJunk,
            unread: context.unread,
            flagged: context.flagged,
            reply: { if let ref = refs.first { reply(ref, mode: .reply, emailId: nil) } },
            replyAll: { if let ref = refs.first { reply(ref, mode: .replyAll, emailId: nil) } },
            forward: { if let ref = refs.first { reply(ref, mode: .forward, emailId: nil) } },
            delete: { delete(refs) },
            archive: { if context.canArchive { move(refs, to: .archive, label: "Archive") } },
            junk: { context.isJunk ? move(refs, to: .inbox, label: "Not Junk") : move(refs, to: .junk, label: "Move to Junk") },
            toggleRead: { model.setRead(refs, context.unread) },
            toggleFlag: { model.setFlagged(refs, !context.flagged) },
            find: { searchFocused = true }
        )
    }
}

/// What the list, the reader and the toolbars can do with conversations.
struct ThreadActions {
    var context: ([ThreadRef]) -> ThreadActionContext
    var reply: (ThreadRef, ComposeMode, String?) -> Void
    var setRead: ([ThreadRef], Bool) -> Void
    var setFlagged: ([ThreadRef], Bool) -> Void
    var archive: ([ThreadRef]) -> Void
    var moveToInbox: ([ThreadRef]) -> Void
    var junk: ([ThreadRef]) -> Void
    var notJunk: ([ThreadRef]) -> Void
    var delete: ([ThreadRef]) -> Void
    var pickMailbox: ([ThreadRef]) -> Void
    var move: ([ThreadRef], Mailbox) -> Void
    var categorize: (String, MailCategory) -> Void
    var setPinned: ([ThreadRef], Bool) -> Void
    var block: (String) -> Void
    var opened: (ThreadRef, Bool) -> Void
}
