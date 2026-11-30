import MailCore
import SwiftUI

struct ThreadListView: View {
    @Environment(MailModel.self) private var model
    let item: SidebarItem
    let list: ThreadListModel
    @Binding var filter: ThreadFilter
    @Binding var selection: Set<ThreadRef>
    @Binding var searchText: String
    let actions: ThreadActions

    @AppStorage(Preferences.inboxFilter) private var inboxFilter = InboxFilter.primary
    @Environment(\.colorScheme) private var colorScheme

    private var showsCategories: Bool {
        switch item {
        case .unified: true
        case let .mailbox(id): model.mailbox(id)?.role == .inbox
        }
    }

    private var query: ListQuery {
        var filter = filter
        if item == .unified { filter.accountIds = model.unifiedAccountIds(filter.accountIds) }
        return ListQuery(item: item, filter: filter, category: showsCategories ? inboxFilter.category : nil)
    }

    private var role: MailboxRole? {
        if case let .mailbox(id) = item { return model.mailbox(id)?.role }
        return nil
    }

    private var searching: Bool { searchText.trimmingCharacters(in: .whitespaces).count > 1 }

    /// Read conversations stay listed under the unread filter while they are selected.
    private var keep: [String] { filter.unread ? selection.map(\.threadId) : [] }

    private var visibleThreads: [ThreadSummary] {
        model.pinnedFirst(list.threads.filter { !model.hiddenKeys.contains($0.key) })
    }

    var body: some View {
        Group {
            if searching {
                SearchResultsView(query: searchText, item: item, selection: $selection)
            } else {
                threadList
            }
        }
        .navigationTitle(model.title(of: item))
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem {
                FilterMenu(filter: $filter, accounts: item == .unified ? model.accounts.filter { !model.isHidden($0.id) } : [])
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsCategories && !searching {
                CategoryBar(selection: $inboxFilter)
            }
        }
        .overlay(alignment: .bottom) { UndoBanner() }
        .task(id: ReloadKey(query: query, revision: model.revision)) {
            await list.load(query, model: model, keep: keep)
        }
        .onChange(of: list.threads, initial: true) {
            model.prefetcher.prefetch(visibleThreads)
        }
    }

    private var subtitle: String {
        let unread = list.threads.filter { $0.unreadCount > 0 }.count
        return unread > 0 && !searching ? "\(unread) unread" : ""
    }

    /// In All Inboxes with several accounts, a faint wash of the account's color tells them apart.
    @ViewBuilder
    private func accountTint(_ thread: ThreadSummary) -> some View {
        if item == .unified, model.accounts.count > 1, let account = model.account(thread.accountId) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Palette.account(account.color).opacity(colorScheme == .dark ? 0.16 : 0.08))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        }
    }

    private func accountName(_ thread: ThreadSummary) -> String? {
        guard item == .unified, model.accounts.count > 1, let account = model.account(thread.accountId) else { return nil }
        return account.displayName.isEmpty ? account.email : account.displayName
    }

    private var threadList: some View {
        List(selection: $selection) {
            ForEach(visibleThreads) { thread in
                ThreadRow(
                    thread: thread,
                    role: role,
                    isPinned: model.isPinned(thread.ref),
                    onArchive: actions.context([thread.ref]).canArchive ? { actions.archive([thread.ref]) } : nil,
                    onDelete: { actions.delete([thread.ref]) }
                )
                    .tag(thread.ref)
                    .listRowBackground(accountTint(thread))
                    .help(accountName(thread) ?? "")
                    .swipeActions(edge: .leading) {
                        Button {
                            actions.setRead([thread.ref], thread.unreadCount > 0)
                        } label: {
                            Label(thread.unreadCount > 0 ? "Read" : "Unread", systemImage: thread.unreadCount > 0 ? "envelope.open" : "envelope.badge")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { actions.delete([thread.ref]) } label: { Label("Delete", systemImage: "trash") }
                        if actions.context([thread.ref]).canArchive {
                            Button { actions.archive([thread.ref]) } label: { Label("Archive", systemImage: "archivebox") }
                                .tint(.purple)
                        }
                        Button { actions.setFlagged([thread.ref], !thread.isFlagged) } label: { Label("Flag", systemImage: "flag") }
                            .tint(.orange)
                    }
                    .onAppear {
                        if thread.key == visibleThreads.last?.key {
                            Task { await list.loadMore(model: model, keep: keep) }
                        }
                    }
            }
            footer
        }
        .contextMenu(forSelectionType: ThreadRef.self) { refs in
            ThreadContextMenu(refs: Array(refs), actions: actions, list: list)
        }
        .environment(\.defaultMinListRowHeight, ThreadRow.height)
        .onDeleteCommand { actions.delete(Array(selection)) }
        .overlay {
            if list.isLoading && list.threads.isEmpty {
                ProgressView()
            } else if let error = list.error, list.threads.isEmpty {
                ContentUnavailableView("Could not load messages", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if visibleThreads.isEmpty && list.loadedQuery != nil {
                ContentUnavailableView(filter.isActive ? "No Matching Messages" : "No Messages", systemImage: "tray")
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if list.isLoadingMore {
            HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                .selectionDisabled()
        } else if list.nextCursor == nil && !visibleThreads.isEmpty && !filter.isActive {
            HStack {
                Spacer()
                Button("Load Older Messages") { model.loadOlder(item) }
                    .buttonStyle(.link)
                Spacer()
            }
            .padding(.vertical, 6)
            .selectionDisabled()
        }
    }
}

private struct ReloadKey: Equatable {
    let query: ListQuery
    let revision: Int
}

struct ThreadRow: View {
    @AppStorage(Preferences.showAvatarsInList) private var showAvatars = true
    let thread: ThreadSummary
    let role: MailboxRole?
    var isPinned = false
    var onArchive: (() -> Void)?
    var onDelete: (() -> Void)?
    @State private var hovering = false
    @Environment(\.backgroundProminence) private var backgroundProminence

    private var unread: Bool { thread.unreadCount > 0 }

    /// Every row has the same height: a sender line, a subject line and two preview lines, with the
    /// vertical padding. The list gets it as its minimum row height, so a row the table has not
    /// measured yet (it starts rows at the system's one-line height) is never cut off.
    static let height: CGFloat = {
        let layout = NSLayoutManager()
        let body = layout.defaultLineHeight(for: .preferredFont(forTextStyle: .body))
        let callout = layout.defaultLineHeight(for: .preferredFont(forTextStyle: .callout))
        return (8 + body + 2 + callout + 2 + 2 * callout).rounded(.up)
    }()

    /// In Sent and Drafts, the recipients matter more than the sender.
    private var people: String {
        let outgoing = role == .sent || role == .drafts
        let addresses = outgoing ? thread.latest.to : thread.latest.from
        let names = addresses.map(Addresses.displayName).filter { !$0.isEmpty }
        let text = names.isEmpty ? "(no sender)" : names.joined(separator: ", ")
        return outgoing ? "To: \(text)" : text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 6) {
                if showAvatars {
                    AvatarView(address: thread.latest.from.first, size: 30)
                        .overlay(alignment: .topLeading) {
                            if unread { unreadDot.offset(x: -3, y: -3) }
                        }
                } else if unread {
                    unreadDot.padding(.top, 4)
                }
                quickActions
            }
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(people)
                        .fontWeight(unread ? .semibold : .regular)
                        .lineLimit(1)
                    if thread.messageCount > 1 {
                        Text("\(thread.messageCount)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Pinned")
                    }
                    if thread.isFlagged {
                        Image(systemName: "flag.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Flagged")
                    }
                    if thread.hasAttachment {
                        Image(systemName: "paperclip").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(Dates.short(thread.lastReceivedAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(thread.latest.subject?.isEmpty == false ? thread.latest.subject! : "(no subject)")
                    .font(.callout)
                    .fontWeight(unread ? .medium : .regular)
                    .lineLimit(1)
                Text(thread.latest.preview ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityActions {
            if let onArchive { Button("Archive", action: onArchive) }
            if let onDelete { Button("Delete", action: onDelete) }
        }
    }
}

extension ThreadRow {
    /// On the picture's corner, ringed so it stands out from the picture. White on a selected row.
    var unreadDot: some View {
        Circle()
            .fill(backgroundProminence == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.brand))
            .frame(width: 10, height: 10)
            .overlay(Circle().stroke(.background, lineWidth: 2))
            .accessibilityLabel("Unread")
    }

    /// Archive and delete under the picture, shown while the pointer is over the message. They
    /// keep their space when hidden, so rows do not change height under the pointer.
    @ViewBuilder
    var quickActions: some View {
        if onArchive != nil || onDelete != nil {
            HStack(spacing: 2) {
                if let onArchive {
                    quickButton("Archive", systemImage: "archivebox", action: onArchive)
                }
                if let onDelete {
                    quickButton(role == .trash ? "Delete Permanently" : "Delete", systemImage: "trash", action: onDelete)
                }
            }
            .opacity(hovering ? 1 : 0)
            .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }

    private func quickButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 14, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(title)
        .accessibilityLabel(title)
    }
}

struct ThreadContextMenu: View {
    @Environment(MailModel.self) private var model
    let refs: [ThreadRef]
    let actions: ThreadActions
    let list: ThreadListModel

    var body: some View {
        if !refs.isEmpty {
            let context = actions.context(refs)
            if refs.count == 1, let ref = refs.first {
                Button("Reply") { actions.reply(ref, .reply, nil) }
                Button("Reply All") { actions.reply(ref, .replyAll, nil) }
                Button("Forward") { actions.reply(ref, .forward, nil) }
                Divider()
            }
            Button(context.unread ? "Mark as Read" : "Mark as Unread") { actions.setRead(refs, context.unread) }
            Button(context.flagged ? "Unflag" : "Flag") { actions.setFlagged(refs, !context.flagged) }
            Button(context.pinned ? "Unpin" : "Pin") { actions.setPinned(refs, !context.pinned) }
            Divider()
            if context.canArchive { Button("Archive") { actions.archive(refs) } }
            if context.canMoveToInbox { Button("Move to Inbox") { actions.moveToInbox(refs) } }
            if context.isJunk {
                Button("Not Junk") { actions.notJunk(refs) }
            } else if context.canMarkJunk {
                Button("Move to Junk") { actions.junk(refs) }
            }
            if Set(refs.map(\.accountId)).count == 1, let accountId = refs.first?.accountId {
                Menu("Move to") {
                    ForEach(model.mailboxes(of: accountId).filter { $0.selectable && $0.id != refs.first?.mailboxId }) { mailbox in
                        Button(String(repeating: "    ", count: Int(mailbox.depth)) + MailboxPresentation.name(mailbox)) {
                            actions.move(refs, mailbox)
                        }
                    }
                }
            }
            if context.canCategorize, refs.count == 1, let sender = list.summary(for: refs[0])?.latest.from.first?.email {
                Menu("Always Show Mail from \(sender) in") {
                    ForEach(InboxFilter.categories) { filter in
                        Button(filter.title) { actions.categorize(sender, filter.category!) }
                    }
                }
            }
            if refs.count == 1, let sender = list.summary(for: refs[0])?.latest.from.first?.email,
               model.canBlock(sender), !model.isBlocked(sender) {
                Button("Block \(sender)…") { actions.block(sender) }
            }
            Divider()
            Button(context.deletesForGood ? "Delete Permanently" : "Delete", role: .destructive) { actions.delete(refs) }
        }
    }
}

struct CategoryBar: View {
    @Binding var selection: InboxFilter

    var body: some View {
        Picker("Category", selection: $selection) {
            ForEach(InboxFilter.allCases) { filter in
                Label(filter.title, systemImage: filter.symbol).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .labelStyle(.titleOnly)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct FilterMenu: View {
    @Binding var filter: ThreadFilter
    let accounts: [Account]

    var body: some View {
        Menu {
            Toggle("Unread", isOn: $filter.unread)
            Toggle("Flagged", isOn: $filter.flagged)
            Toggle("Addressed to Me", isOn: $filter.toMe)
            Toggle("Copied to Me", isOn: $filter.ccMe)
            Toggle("With Attachments", isOn: $filter.withAttachment)
            Picker("Received", selection: $filter.since) {
                Text("Any Time").tag(Double?.none)
                Text("Today").tag(Optional(Self.since(days: 0)))
                Text("Last 7 Days").tag(Optional(Self.since(days: 7)))
                Text("Last 30 Days").tag(Optional(Self.since(days: 30)))
            }
            if accounts.count > 1 {
                Divider()
                ForEach(accounts) { account in
                    Toggle(account.displayName.isEmpty ? account.email : account.displayName, isOn: Binding(
                        get: { filter.accountIds.contains(account.id) },
                        set: { on in
                            filter.accountIds.removeAll { $0 == account.id }
                            if on { filter.accountIds.append(account.id) }
                        }
                    ))
                }
            }
            if filter.isActive {
                Divider()
                Button("Clear Filters") { filter = .none }
            }
        } label: {
            Label("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .help("Filter messages")
    }

    /// Midnight, `days` ago, in milliseconds; rounded to the day so the menu can tell which is chosen.
    static func since(days: Int) -> Double {
        let start = Calendar.current.startOfDay(for: Date())
        let date = Calendar.current.date(byAdding: .day, value: -days, to: start) ?? start
        return date.timeIntervalSince1970 * 1000
    }
}

struct UndoBanner: View {
    @Environment(MailModel.self) private var model

    var body: some View {
        if let entry = model.undo {
            HStack(spacing: 12) {
                Text(entry.label)
                    .lineLimit(1)
                Button("Undo") { Task { await model.performUndo() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button { model.dismissUndo() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 6, y: 2)
            .padding(.bottom, 14)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(entry.id)
        }
    }
}
