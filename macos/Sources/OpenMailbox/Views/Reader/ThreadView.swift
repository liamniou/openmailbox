import MailCore
import SwiftUI
import UniformTypeIdentifiers

struct ThreadView: View {
    @Environment(MailModel.self) private var model
    let ref: ThreadRef
    let actions: ThreadActions

    @State private var emails: [EmailSummary] = []
    @State private var expanded: Set<String> = []
    @State private var error: String?
    @State private var markedRead = false

    private var subject: String {
        emails.last?.subject?.isEmpty == false ? emails.last!.subject! : "(no subject)"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !emails.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(subject)
                            .font(.title2.weight(.semibold))
                            .textSelection(.enabled)
                        if let mailbox = model.mailbox(ref.mailboxId) {
                            Label {
                                Text([MailboxPresentation.name(mailbox), model.accounts.count > 1 ? model.account(ref.accountId)?.displayName : nil]
                                    .compactMap { $0 }.joined(separator: " — "))
                            } icon: {
                                Image(systemName: MailboxPresentation.symbol(mailbox))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 4)
                }
                ForEach(emails) { email in
                    MessageCard(
                        email: email,
                        isExpanded: expanded.contains(email.id),
                        toggle: { toggle(email.id) },
                        ref: ref,
                        actions: actions
                    )
                }
            }
            .padding(20)
        }
        .overlay {
            if let error, emails.isEmpty {
                ContentUnavailableView("Could not open the conversation", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if emails.isEmpty {
                ProgressView()
            }
        }
        .toolbar { ThreadToolbar(refs: [ref], actions: actions) }
        .task(id: model.revision) { await load() }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func load() async {
        do {
            let loaded = try await model.threadEmails(ref)
            if emails.isEmpty {
                // Unread messages and the latest one open; the rest stay folded.
                expanded = Set(loaded.filter { !$0.isSeen }.map(\.id))
                if let last = loaded.last { expanded.insert(last.id) }
            }
            emails = loaded
            error = nil
            if !markedRead {
                markedRead = true
                actions.opened(ref, loaded.contains { !$0.isSeen })
            }
        } catch {
            self.error = CoreErrors.describe(error)
        }
    }
}

struct ThreadToolbar: ToolbarContent {
    let refs: [ThreadRef]
    let actions: ThreadActions

    private var context: ThreadActionContext { actions.context(refs) }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if context.canArchive {
                Button { actions.archive(refs) } label: { Label("Archive", systemImage: "archivebox") }
                    .help("Archive")
            }
            if context.canMoveToInbox {
                Button { actions.moveToInbox(refs) } label: { Label("Move to Inbox", systemImage: "tray.and.arrow.down") }
                    .help("Move to Inbox")
            }
            Button { actions.delete(refs) } label: { Label("Delete", systemImage: "trash") }
                .help(context.deletesForGood ? "Delete permanently" : "Delete")
            if context.isJunk {
                Button { actions.notJunk(refs) } label: { Label("Not Junk", systemImage: "checkmark.shield") }
                    .help("Not junk")
            } else if context.canMarkJunk {
                Button { actions.junk(refs) } label: { Label("Junk", systemImage: "xmark.bin") }
                    .help("Move to Junk")
            }
            Button { actions.pickMailbox(refs) } label: { Label("Move", systemImage: "folder") }
                .help("Move to a folder")
                .disabled(Set(refs.map(\.accountId)).count != 1)
            Button { actions.setFlagged(refs, !context.flagged) } label: {
                Label(context.flagged ? "Unflag" : "Flag", systemImage: context.flagged ? "flag.slash" : "flag")
            }
            .help(context.flagged ? "Unflag" : "Flag")
            Button { actions.setRead(refs, context.unread) } label: {
                Label(context.unread ? "Mark as Read" : "Mark as Unread", systemImage: context.unread ? "envelope.open" : "envelope.badge")
            }
            .help(context.unread ? "Mark as read" : "Mark as unread")
        }
        if refs.count == 1, let ref = refs.first {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { actions.reply(ref, .reply, nil) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                    .help("Reply")
                Button { actions.reply(ref, .replyAll, nil) } label: { Label("Reply All", systemImage: "arrowshape.turn.up.left.2") }
                    .help("Reply all")
                Button { actions.reply(ref, .forward, nil) } label: { Label("Forward", systemImage: "arrowshape.turn.up.right") }
                    .help("Forward")
            }
        }
    }
}

struct MessageCard: View {
    @Environment(MailModel.self) private var model
    let email: EmailSummary
    let isExpanded: Bool
    let toggle: () -> Void
    let ref: ThreadRef
    let actions: ThreadActions

    private var sender: Address? { email.from.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
            if isExpanded {
                MessageBodyView(email: email)
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(address: sender, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Addresses.displayName(sender))
                        .fontWeight(.semibold)
                    if let address = sender?.email, sender?.name?.isEmpty == false {
                        Text(address)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    blockButton
                    if !email.isSeen {
                        Circle().fill(Palette.brand).frame(width: 7, height: 7)
                    }
                    if email.isFlagged {
                        Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange)
                    }
                }
                if isExpanded {
                    recipients("To", email.to)
                    recipients("Cc", email.cc)
                } else if let preview = email.preview {
                    Text(preview)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 8)
            Text(Dates.long(email.receivedAt))
                .font(.caption)
                .foregroundStyle(.secondary)
            if isExpanded {
                Menu {
                    Button("Reply") { actions.reply(ref, .reply, email.id) }
                    Button("Reply All") { actions.reply(ref, .replyAll, email.id) }
                    Button("Forward") { actions.reply(ref, .forward, email.id) }
                    Divider()
                    Button(email.isSeen ? "Mark as Unread" : "Mark as Read") { model.setRead(emailIds: [email.id], !email.isSeen) }
                    Button(email.isFlagged ? "Unflag" : "Flag") { model.setFlagged(emailIds: [email.id], !email.isFlagged) }
                    if let address = sender?.email {
                        Divider()
                        Button("Copy Address") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(address, forType: .string)
                        }
                        Button("New Message to \(address)") {
                            var request = ComposeRequest(accountId: ref.accountId)
                            request.to = address
                            model.compose(request)
                        }
                        if model.mailbox(ref.mailboxId)?.role == .inbox {
                            Menu("Always Show Mail from This Sender in") {
                                ForEach(InboxFilter.categories) { filter in
                                    Button(filter.title) { actions.categorize(address, filter.category!) }
                                }
                            }
                        }
                        if model.canBlock(address) {
                            if model.isBlocked(address) {
                                Button("Unblock \(address)") { model.unblock(address) }
                            } else {
                                Button("Block \(address)…") { actions.block(address) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    /// Next to the sender's address: blocks them, or unblocks them when their mail is seen in Trash.
    @ViewBuilder
    private var blockButton: some View {
        if let address = sender?.email, model.canBlock(address) {
            let blocked = model.isBlocked(address)
            Button {
                if blocked { model.unblock(address) } else { actions.block(address) }
            } label: {
                Label(blocked ? "Unblock" : "Block", systemImage: blocked ? "hand.raised.slash" : "hand.raised")
                    .labelStyle(.iconOnly)
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(blocked ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .help(blocked ? "Unblock \(address)" : "Block \(address)")
        }
    }

    @ViewBuilder
    private func recipients(_ label: String, _ addresses: [Address]) -> some View {
        if !addresses.isEmpty {
            Text("\(label): \(addresses.map(Addresses.format).joined(separator: ", "))")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }
}

struct MessageBodyView: View {
    @Environment(MailModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(Preferences.allowRemoteImages) private var allowRemoteImagesAlways = false
    let email: EmailSummary

    @State private var rendered: RenderedBody?
    @State private var error: String?
    @State private var allowRemote = false
    @State private var height: CGFloat = 80
    @State private var confirmUnsubscribe = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let rendered {
                if rendered.hasRemoteContent && !(allowRemote || allowRemoteImagesAlways) {
                    banner(systemImage: "photo", text: "Remote images are blocked to protect your privacy.") {
                        Button("Load Images") { allowRemote = true }
                    }
                }
                if rendered.unsubscribe != nil {
                    banner(systemImage: "envelope.badge.shield.half.filled", text: "This message is from a mailing list.") {
                        Button("Unsubscribe") { confirmUnsubscribe = true }
                    }
                }
                HTMLView(
                    document: HTML.readerDocument(
                        rendered.html ?? HTML.linked(rendered.text),
                        allowRemoteContent: allowRemote || allowRemoteImagesAlways,
                        dark: colorScheme == .dark
                    ),
                    darken: colorScheme == .dark && rendered.html != nil,
                    height: $height,
                    openMailto: { url in if let request = ComposeRequest(mailto: url) { model.compose(request) } }
                )
                .frame(height: height)
                if !rendered.attachments.isEmpty {
                    AttachmentsView(emailId: email.id, attachments: rendered.attachments)
                }
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .task(id: email.id) {
            do {
                rendered = try await model.body(email.id)
            } catch {
                self.error = CoreErrors.describe(error)
            }
        }
        .confirmationDialog("Unsubscribe from this mailing list?", isPresented: $confirmUnsubscribe) {
            Button("Unsubscribe") { unsubscribe() }
        }
    }

    private func banner(systemImage: String, text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            Image(systemName: systemImage).foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary)
            Spacer()
            action().controlSize(.small)
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func unsubscribe() {
        Task {
            do {
                switch try await model.unsubscribe(emailId: email.id) {
                case .done:
                    model.alert = AlertMessage(title: "Unsubscribed", message: "The sender was asked to remove you from this list.")
                case let .openInBrowser(url):
                    if let url = URL(string: url) {
                        if url.scheme?.lowercased() == "mailto", let request = ComposeRequest(mailto: url) {
                            model.compose(request)
                        } else {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } catch {
                model.alert = AlertMessage(title: "Could not unsubscribe", message: CoreErrors.describe(error))
            }
        }
    }
}

struct AttachmentsView: View {
    let emailId: String
    let attachments: [Attachment]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(attachments, id: \.index) { attachment in
                AttachmentChip(emailId: emailId, attachment: attachment)
            }
        }
    }
}

private struct AttachmentChip: View {
    @Environment(MailModel.self) private var model
    let emailId: String
    let attachment: Attachment
    @State private var busy = false

    private var icon: NSImage {
        NSWorkspace.shared.icon(for: UTType(mimeType: attachment.mimeType) ?? UTType(filenameExtension: (attachment.filename as NSString).pathExtension) ?? .data)
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(attachment.filename)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(ByteCount.format(attachment.size))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("Open \(attachment.filename)")
        .contextMenu {
            Button("Open", action: open)
            Button("Save As…", action: saveAs)
        }
    }

    private func fetch() async -> URL? {
        busy = true
        defer { busy = false }
        do {
            return try await model.saveAttachment(emailId: emailId, index: attachment.index)
        } catch {
            model.alert = AlertMessage(title: "Could not download \(attachment.filename)", message: CoreErrors.describe(error))
            return nil
        }
    }

    private func open() {
        Task {
            if let url = await fetch() { NSWorkspace.shared.open(url) }
        }
    }

    private func saveAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.filename
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            guard let file = await fetch() else { return }
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: file, to: destination)
            } catch {
                model.alert = AlertMessage(title: "Could not save \(attachment.filename)", message: error.localizedDescription)
            }
        }
    }
}
