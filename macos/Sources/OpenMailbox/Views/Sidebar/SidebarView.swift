import MailCore
import SwiftUI

struct SidebarView: View {
    @Environment(MailModel.self) private var model
    @Binding var selection: SidebarItem?
    @AppStorage("collapsedMailboxes") private var collapsedStorage = ""
    @AppStorage("expandedMoreAccounts") private var expandedMoreStorage = ""
    @AppStorage("collapsedAccounts") private var collapsedAccountsStorage = ""
    @State private var addingAccount = false
    @State private var passwordAccount: Account?

    private var collapsed: Set<String> {
        Set(collapsedStorage.split(separator: ",").map(String.init))
    }

    private var expandedMore: Set<String> {
        Set(expandedMoreStorage.split(separator: ",").map(String.init))
    }

    private var collapsedAccounts: Set<String> {
        Set(collapsedAccountsStorage.split(separator: ",").map(String.init))
    }

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("All Inboxes", systemImage: "tray.2")
                    .badge(model.inboxUnreadCount)
                    .tag(SidebarItem.unified)
            }
            ForEach(model.accounts) { account in
                Section {
                    if !collapsedAccounts.contains(account.id) {
                        accountFolders(account)
                    }
                } header: {
                    AccountHeader(
                        account: account,
                        isCollapsed: collapsedAccounts.contains(account.id),
                        toggleCollapsed: { toggleAccount(account.id) },
                        enterPassword: { passwordAccount = account }
                    )
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: selection, initial: true) { revealSelection() }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { addingAccount = true } label: { Label("Add Account", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .help("Add an account")
                Spacer()
                Button { model.syncNow() } label: { Label("Get New Mail", systemImage: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .help("Get new mail for every account")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .sheet(isPresented: $addingAccount) { AddAccountView() }
        .sheet(item: $passwordAccount) { account in PasswordView(account: account) }
    }

    @ViewBuilder
    private func accountFolders(_ account: Account) -> some View {
        let mailboxes = model.mailboxes(of: account.id)
        ForEach(SidebarFolders.main(mailboxes)) { mailbox in
            MailboxRow(mailbox: mailbox, depth: 0, isParent: false, isCollapsed: false, toggle: {})
                .tag(SidebarItem.mailbox(mailbox.id))
        }
        let more = SidebarFolders.more(mailboxes)
        if !more.isEmpty {
            let expanded = expandedMore.contains(account.id)
            MoreRow(
                expanded: expanded,
                hiddenCount: more.count,
                badge: expanded ? 0 : SidebarFolders.hiddenBadge(more),
                toggle: { toggleMore(account.id) }
            )
            .selectionDisabled()
            if expanded {
                ForEach(SidebarFolders.visible(more, collapsed: collapsed)) { row in
                    MailboxRow(
                        mailbox: row.mailbox,
                        depth: row.depth + 1,
                        isParent: row.isParent,
                        isCollapsed: collapsed.contains(row.id),
                        toggle: { toggle(row.id) }
                    )
                    .tag(SidebarItem.mailbox(row.id))
                    .selectionDisabled(!row.mailbox.selectable)
                }
            }
        }
    }

    /// A folder opened from elsewhere (a notification, a search) gets its row shown.
    private func revealSelection() {
        guard case let .mailbox(id)? = selection, let mailbox = model.mailbox(id) else { return }
        if collapsedAccounts.contains(mailbox.accountId) { toggleAccount(mailbox.accountId) }
        guard mailbox.role == nil else { return }
        if !expandedMore.contains(mailbox.accountId) { toggleMore(mailbox.accountId) }
        var set = collapsed
        var parentId = mailbox.parentId
        while let id = parentId {
            set.remove(id)
            parentId = model.mailbox(id)?.parentId
        }
        if set != collapsed { collapsedStorage = set.sorted().joined(separator: ",") }
    }

    private func toggleMore(_ accountId: String) {
        var set = expandedMore
        if set.contains(accountId) { set.remove(accountId) } else { set.insert(accountId) }
        withAnimation(.easeInOut(duration: 0.15)) {
            expandedMoreStorage = set.sorted().joined(separator: ",")
        }
    }

    private func toggleAccount(_ accountId: String) {
        var set = collapsedAccounts
        if set.contains(accountId) { set.remove(accountId) } else { set.insert(accountId) }
        withAnimation(.easeInOut(duration: 0.15)) {
            collapsedAccountsStorage = set.sorted().joined(separator: ",")
        }
    }

    private func toggle(_ id: String) {
        var set = collapsed
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        collapsedStorage = set.sorted().joined(separator: ",")
    }
}

private struct MoreRow: View {
    let expanded: Bool
    let hiddenCount: Int
    let badge: Int
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .font(.caption2.weight(.bold))
                    .frame(width: 10)
                Label(expanded ? "Less" : "More", systemImage: "ellipsis.circle")
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .badge(badge)
        .help(expanded ? "Hide the other folders" : "Show \(hiddenCount) more folder\(hiddenCount == 1 ? "" : "s")")
        .accessibilityLabel(expanded ? "Hide other folders" : "Show \(hiddenCount) more folders")
    }
}

private struct MailboxRow: View {
    let mailbox: Mailbox
    let depth: Int
    let isParent: Bool
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if isParent {
                    Button(action: toggle) {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear
                }
            }
            .frame(width: 10)
            Label(MailboxPresentation.name(mailbox), systemImage: MailboxPresentation.symbol(mailbox))
                .foregroundStyle(mailbox.selectable ? .primary : .secondary)
        }
        .padding(.leading, CGFloat(depth) * 12)
        .badge(MailboxPresentation.badge(mailbox))
    }
}

private struct AccountHeader: View {
    @Environment(MailModel.self) private var model
    let account: Account
    let isCollapsed: Bool
    let toggleCollapsed: () -> Void
    let enterPassword: () -> Void

    private var name: String { account.displayName.isEmpty ? account.email : account.displayName }

    var body: some View {
        let hidden = model.isHidden(account.id)
        HStack(spacing: 6) {
            Button(action: toggleCollapsed) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .font(.caption2.weight(.bold))
                    .frame(width: 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(isCollapsed ? "Show \(name)'s folders" : "Hide \(name)'s folders")
            .accessibilityLabel(isCollapsed ? "Show folders" : "Hide folders")
            Circle()
                .fill(Palette.account(account.color))
                .frame(width: 7, height: 7)
            Text(name)
                .lineLimit(1)
                .foregroundStyle(hidden ? .tertiary : .secondary)
            Spacer(minLength: 4)
            status
            Button { model.setHidden(account.id, !hidden) } label: {
                Image(systemName: hidden ? "eye.slash" : "eye")
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(hidden ? .tertiary : .secondary)
            .help(hidden ? "Show \(name)'s mail in All Inboxes" : "Hide \(name)'s mail from All Inboxes")
            .accessibilityLabel(hidden ? "Show in All Inboxes" : "Hide from All Inboxes")
            // Lines the eye up with the folders' unread counts below it.
            .padding(.trailing, 8)
        }
        .contextMenu {
            Button("Get New Mail") { model.syncNow(account.id) }
            Button("Enter Password…", action: enterPassword)
            Button(hidden ? "Show in All Inboxes" : "Hide from All Inboxes") { model.setHidden(account.id, !hidden) }
            SettingsLink { Text("Account Settings…") }
        }
    }

    @ViewBuilder
    private var status: some View {
        if model.authRequired.contains(account.id) {
            Button(action: enterPassword) {
                Image(systemName: "key.fill").foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .help("The server needs the password again")
        } else {
            switch model.syncStatus[account.id] {
            case .syncing:
                ProgressView().controlSize(.mini)
            case let .failed(_, message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help(message)
            case .offline:
                Image(systemName: "wifi.slash")
                    .foregroundStyle(.secondary)
                    .help("Offline")
            default:
                EmptyView()
            }
        }
    }
}

/// Picks a folder of an account to move conversations to.
struct MovePicker: View {
    @Environment(MailModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let accountId: String
    let pick: (Mailbox) -> Void
    @State private var chosen: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move to…").font(.headline)
            List(model.mailboxes(of: accountId).filter(\.selectable), selection: $chosen) { mailbox in
                Label(MailboxPresentation.name(mailbox), systemImage: MailboxPresentation.symbol(mailbox))
                    .padding(.leading, CGFloat(mailbox.depth) * 12)
                    .tag(mailbox.id)
            }
            .frame(minHeight: 260)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move") {
                    if let chosen, let mailbox = model.mailbox(chosen) { pick(mailbox) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen == nil)
            }
        }
        .padding()
        .frame(width: 340)
    }
}
