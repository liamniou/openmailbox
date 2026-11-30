import MailCore
import SwiftUI
import UniformTypeIdentifiers

struct ComposerAttachment: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let filename: String
    let mimeType: String
    let size: Int64

    init(url: URL, filename: String? = nil) {
        self.url = url
        self.filename = filename ?? url.lastPathComponent
        let type = UTType(filenameExtension: url.pathExtension)
        mimeType = type?.preferredMIMEType ?? "application/octet-stream"
        size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
    }
}

struct ComposeView: View {
    static let maxAttachmentBytes: Int64 = 26_214_400

    @Environment(MailModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let request: ComposeRequest

    private struct Original {
        let email: EmailSummary
        let html: String
        let text: String
        let attribution: String
    }

    @State private var accountId = ""
    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var showCcBcc = false
    @State private var subject = ""
    @State private var text = ""
    @State private var signature = ""
    @State private var attachments: [ComposerAttachment] = []
    @State private var original: Original?
    @State private var includeOriginal = true
    @State private var originalHeight: CGFloat = 120
    @State private var prepared = false
    @State private var sending = false
    @State private var error: String?
    @State private var confirmNoSubject = false
    @State private var dropTargeted = false
    @FocusState private var bodyFocused: Bool

    private var mode: ComposeMode { request.mode }
    private var attachmentsSize: Int64 { attachments.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            headerFields
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollDisabled(true)
                        .frame(minHeight: original == nil ? 320 : 180)
                        .focused($bodyFocused)
                    if let original {
                        originalSection(original)
                    }
                }
                .padding(16)
            }
            if !attachments.isEmpty {
                Divider()
                attachmentList
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Palette.brand, lineWidth: 3)
                    .padding(4)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: drop)
        .disabled(sending)
        .navigationTitle(subject.isEmpty ? mode.title : subject)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: trySend) {
                    if sending { ProgressView().controlSize(.small) } else { Label("Send", systemImage: "paperplane.fill") }
                }
                .help("Send (⌘⇧D)")
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: pickFiles) { Label("Attach", systemImage: "paperclip") }
                    .help("Attach files (⌘⇧A)")
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                Toggle(isOn: $showCcBcc) { Label("Cc and Bcc", systemImage: "person.2") }
                    .help("Show Cc and Bcc")
            }
        }
        .alert("Cannot send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .confirmationDialog("Send this message without a subject?", isPresented: $confirmNoSubject) {
            Button("Send") { send() }
        }
        .task { await prepare() }
        .onChange(of: accountId) { oldValue, newValue in swapSignature(from: oldValue, to: newValue) }
        .frame(minWidth: 560, minHeight: 420)
    }

    // MARK: Layout

    private var headerFields: some View {
        VStack(spacing: 0) {
            AddressField(label: "To:", text: $to)
            Divider()
            if showCcBcc || !cc.isEmpty || !bcc.isEmpty {
                AddressField(label: "Cc:", text: $cc)
                Divider()
                AddressField(label: "Bcc:", text: $bcc)
                Divider()
            }
            fieldRow("Subject:") {
                TextField("", text: $subject)
                    .textFieldStyle(.plain)
            }
            Divider()
            fieldRow("From:") {
                Picker("From", selection: $accountId) {
                    ForEach(model.accounts) { account in
                        Text(Addresses.format(Address(name: account.displayName, email: account.email))).tag(account.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
            }
        }
        .padding(.horizontal, 12)
    }

    private func fieldRow(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
            content()
        }
        .padding(.vertical, 7)
    }

    private func originalSection(_ original: Original) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode != .forward {
                Toggle("Include the original message", isOn: $includeOriginal)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }
            if includeOriginal || mode == .forward {
                Text(original.attribution)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HTMLView(
                    document: HTML.readerDocument(original.html, allowRemoteContent: false, dark: colorScheme == .dark),
                    darken: colorScheme == .dark,
                    height: $originalHeight,
                    openMailto: { _ in }
                )
                .frame(height: min(originalHeight, 600))
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.separator).frame(width: 2)
                }
            }
        }
    }

    private var attachmentList: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: attachment.url.path))
                            .resizable()
                            .frame(width: 20, height: 20)
                        Text(attachment.filename).lineLimit(1)
                        Text(ByteCount.format(Double(attachment.size))).foregroundStyle(.secondary)
                        Button { attachments.removeAll { $0.id == attachment.id } } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove")
                    }
                    .font(.callout)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                }
            }
            .padding(10)
        }
    }

    // MARK: Preparing

    private func prepare() async {
        guard !prepared else { return }
        prepared = true
        accountId = request.accountId.flatMap { model.account($0)?.id } ?? model.accounts.first?.id ?? ""
        to = request.to ?? ""
        cc = request.cc ?? ""
        subject = request.subject ?? ""
        showCcBcc = !cc.isEmpty
        signature = Signatures.block(accountId)
        text = (request.body ?? "") + signature
        bodyFocused = true

        guard mode != .new, let thread = request.thread else { return }
        do {
            let emails = try await model.threadEmails(thread)
            guard let email = emails.first(where: { $0.id == request.emailId }) ?? emails.last else { return }
            let body = try await model.body(email.id)
            let prefill = Prefill.make(mode: mode, email: email, ownAddresses: model.ownAddresses, formattedDate: Dates.long(email.receivedAt))
            to = Addresses.format(prefill.to)
            cc = Addresses.format(prefill.cc)
            showCcBcc = !cc.isEmpty
            subject = prefill.subject
            original = Original(email: email, html: body.html ?? HTML.linked(body.text), text: body.text, attribution: prefill.attribution)
            if mode == .forward {
                for attachment in body.attachments {
                    let url = try await model.saveAttachment(emailId: email.id, index: attachment.index)
                    attachments.append(ComposerAttachment(url: url, filename: attachment.filename))
                }
            }
        } catch {
            self.error = "The original message could not be loaded: \(CoreErrors.describe(error))"
        }
    }

    private func swapSignature(from old: String, to new: String) {
        guard !old.isEmpty else { return }
        let replacement = Signatures.block(new)
        if !signature.isEmpty, text.hasSuffix(signature) {
            text = String(text.dropLast(signature.count)) + replacement
        } else if signature.isEmpty {
            text += replacement
        }
        signature = replacement
    }

    // MARK: Attachments

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in add([url]) }
            }
        }
        return true
    }

    private func add(_ urls: [URL]) {
        let added = urls.map { ComposerAttachment(url: $0) }
        guard attachmentsSize + added.reduce(0, { $0 + $1.size }) <= Self.maxAttachmentBytes else {
            error = "Attachments are limited to \(ByteCount.format(Double(Self.maxAttachmentBytes))) per message."
            return
        }
        attachments += added
    }

    // MARK: Sending

    private func trySend() {
        if subject.trimmingCharacters(in: .whitespaces).isEmpty {
            confirmNoSubject = true
        } else {
            send()
        }
    }

    private func send() {
        let toList = Addresses.parse(to)
        let ccList = Addresses.parse(cc)
        let bccList = Addresses.parse(bcc)
        let all = toList + ccList + bccList
        guard !all.isEmpty else { return error = "Add at least one recipient." }
        let invalid = Addresses.invalid(all)
        guard invalid.isEmpty else { return error = "These addresses are not valid: \(invalid.map(\.email).joined(separator: ", "))" }
        guard model.account(accountId) != nil else { return error = "Choose the account to send from." }

        let quoted = original.flatMap { includeOriginal || mode == .forward ? $0 : nil }
        let draft = Draft(
            accountId: accountId,
            to: toList,
            cc: ccList,
            bcc: bccList,
            subject: subject.trimmingCharacters(in: .whitespaces),
            bodyText: quoted.map { Prefill.bodyText(mode: mode, written: text, attribution: $0.attribution, original: $0.text) } ?? text,
            bodyHtml: quoted.map { Prefill.bodyHTML(mode: mode, written: text, attribution: $0.attribution, originalHTML: $0.html) }
                ?? Prefill.bodyHTML(mode: .new, written: text, attribution: "", originalHTML: ""),
            inReplyToEmailId: mode == .reply || mode == .replyAll ? original?.email.id : nil,
            draftEmailId: nil,
            attachments: attachments.map { OutgoingAttachment(path: $0.url.path, filename: $0.filename, mimeType: $0.mimeType) },
            from: nil,
            calendar: nil
        )
        sending = true
        Task {
            do {
                try await model.send(draft)
                dismiss()
            } catch {
                sending = false
                self.error = CoreErrors.describe(error)
            }
        }
    }
}

/// A recipients field that suggests addresses from past mail as you type.
struct AddressField: View {
    @Environment(MailModel.self) private var model
    let label: String
    @Binding var text: String
    @FocusState private var focused: Bool
    @State private var suggestions: [Address] = []

    private var token: String {
        let separators = CharacterSet(charactersIn: ",;")
        let last = text.components(separatedBy: separators).last ?? ""
        return last.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(label)
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .trailing)
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { if let first = suggestions.first { apply(first) } }
            }
            .padding(.vertical, 7)
            if focused && !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(suggestions, id: \.email) { suggestion in
                        Button { apply(suggestion) } label: {
                            HStack(spacing: 6) {
                                AvatarView(address: suggestion, size: 18)
                                Text(Addresses.displayName(suggestion))
                                if suggestion.name?.isEmpty == false {
                                    Text(suggestion.email).foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.callout)
                .padding(.leading, 68)
                .padding(.bottom, 8)
            }
        }
        .task(id: token) {
            let query = token
            guard query.count >= 2, !query.contains("@") || !Addresses.isEmail(query) else { return suggestions = [] }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let present = Set(Addresses.parse(text).dropLast().map { $0.email.lowercased() })
            suggestions = await model.suggestAddresses(query).filter { !present.contains($0.email.lowercased()) }
        }
    }

    private func apply(_ address: Address) {
        var parts = Addresses.parse(text)
        if !parts.isEmpty { parts.removeLast() }
        parts.append(address)
        text = Addresses.format(parts) + ", "
        suggestions = []
    }
}
