import MailCore
import SwiftUI

struct AddAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var provider: MailProvider?

    var body: some View {
        Group {
            if let provider {
                AccountSetupForm(provider: provider, back: { self.provider = nil }, done: { dismiss() })
            } else {
                providerGrid
            }
        }
        .frame(width: 480)
    }

    private var providerGrid: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add an Account")
                .font(.title2.weight(.semibold))
            Text("Choose your mail provider. Open Mailbox connects to it directly over IMAP and SMTP.")
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(MailProvider.all) { provider in
                    Button { self.provider = provider } label: {
                        HStack(spacing: 10) {
                            Image(systemName: provider.symbol)
                                .font(.title2)
                                .foregroundStyle(Palette.color(UInt32(provider.tint.dropFirst(), radix: 16) ?? 0))
                                .frame(width: 30)
                            Text(provider.kind == .other ? "Other IMAP Account" : provider.name)
                                .font(.headline)
                            Spacer()
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Microsoft accounts need OAuth and are not supported yet.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
    }
}

private struct AccountSetupForm: View {
    @Environment(MailModel.self) private var model
    let provider: MailProvider
    let back: () -> Void
    let done: () -> Void

    private enum Phase { case idle, discovering, connecting }

    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var ovhOffer = OVHOffer.all[0]
    @State private var servers: ServerConfig?
    @State private var manual = false
    @State private var phase = Phase.idle
    @State private var error: String?

    private var canSubmit: Bool {
        Addresses.isEmail(email) && !password.isEmpty && phase == .idle && (!manual || servers.map(Self.complete) == true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .disabled(phase != .idle)
                Text(provider.kind == .other ? "Other IMAP Account" : provider.name)
                    .font(.title2.weight(.semibold))
            }
            Form {
                if provider.kind == .ovhcloud {
                    Picker("Offer", selection: $ovhOffer) {
                        ForEach(OVHOffer.all) { offer in Text(offer.name).tag(offer) }
                    }
                }
                TextField("Email", text: $email, prompt: Text("name@example.com"))
                    .textContentType(.emailAddress)
                SecureField("Password", text: $password, prompt: Text(provider.appPasswordHelp == nil ? "Required" : "App password"))
                    .textContentType(.password)
                TextField("Your name", text: $displayName, prompt: Text("Shown to the people you write to"))
                if let help = provider.appPasswordHelp {
                    Link("How do I create an app password?", destination: help)
                        .font(.callout)
                }
                if manual, servers != nil {
                    ServerSettingsForm(servers: Binding(get: { servers! }, set: { servers = $0 }), editableHosts: provider.editableServers || provider.kind == .other || (provider.kind == .ovhcloud && ovhOffer.editableHost))
                }
            }
            .formStyle(.grouped)
            .disabled(phase != .idle)

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
                    .textSelection(.enabled)
            }
            HStack {
                if !manual {
                    Button("Server Settings…") { Task { await showManualSettings() } }
                        .disabled(phase != .idle)
                }
                Spacer()
                if phase != .idle {
                    ProgressView().controlSize(.small)
                    Text(phase == .discovering ? "Looking for servers…" : "Connecting…")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                Button("Cancel", action: done)
                    .keyboardShortcut(.cancelAction)
                Button("Sign In") { Task { await submit() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
        }
        .padding(24)
        .onAppear(perform: applyPreset)
        .onChange(of: ovhOffer) { applyPreset() }
        .onChange(of: email) {
            if provider.servers == nil && provider.kind != .ovhcloud && !manual { servers = nil }
        }
    }

    private func applyPreset() {
        if provider.kind == .ovhcloud {
            servers = ovhOffer.servers
            manual = ovhOffer.editableHost
        } else {
            servers = provider.servers
            manual = provider.editableServers && provider.kind != .other
        }
    }

    private static func complete(_ servers: ServerConfig) -> Bool {
        !servers.imap.host.isEmpty && !servers.smtp.host.isEmpty && servers.imap.port > 0 && servers.smtp.port > 0
    }

    private func emptyServers() -> ServerConfig {
        ServerConfig(
            imap: ServerEndpoint(host: "", port: 993, security: .tls),
            smtp: ServerEndpoint(host: "", port: 465, security: .tls),
            username: email,
            smtpUsername: nil
        )
    }

    private func showManualSettings() async {
        if servers == nil {
            phase = .discovering
            let discovered = Addresses.isEmail(email) ? try? await model.discover(email) : nil
            servers = discovered ?? emptyServers()
            phase = .idle
        }
        manual = true
    }

    private func submit() async {
        error = nil
        defer { phase = .idle }
        do {
            var configuration = servers
            if configuration == nil {
                phase = .discovering
                configuration = try await model.discover(email)
                servers = configuration
            }
            guard var configuration else { return }
            // A pasted server name often carries a space or line break, which fails the name lookup.
            configuration.imap.host = configuration.imap.host.trimmingCharacters(in: .whitespacesAndNewlines)
            configuration.smtp.host = configuration.smtp.host.trimmingCharacters(in: .whitespacesAndNewlines)
            configuration.username = configuration.username.trimmingCharacters(in: .whitespacesAndNewlines)
            servers = configuration
            let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
            phase = .connecting
            let name = displayName.trimmingCharacters(in: .whitespaces)
            _ = try await model.addAccount(
                AccountConfig(
                    email: address,
                    displayName: name.isEmpty ? address : name,
                    username: configuration.username.isEmpty ? address : configuration.username,
                    smtpUsername: configuration.smtpUsername,
                    imap: configuration.imap,
                    smtp: configuration.smtp
                ),
                password: password
            )
            done()
        } catch {
            self.error = CoreErrors.describe(error)
            if case .Auth = error as? CoreError {} else {
                if servers == nil { servers = emptyServers() }
                manual = true
            }
        }
    }
}

struct ServerSettingsForm: View {
    @Binding var servers: ServerConfig
    var editableHosts = true

    var body: some View {
        Section("Incoming mail (IMAP)") {
            endpoint($servers.imap)
        }
        Section("Outgoing mail (SMTP)") {
            endpoint($servers.smtp)
        }
        Section {
            TextField("User name", text: $servers.username, prompt: Text("Usually your email address"))
        }
    }

    @ViewBuilder
    private func endpoint(_ endpoint: Binding<ServerEndpoint>) -> some View {
        TextField("Server", text: endpoint.host, prompt: Text("mail.example.com"))
            .disabled(!editableHosts)
        TextField("Port", value: endpoint.port, format: .number.grouping(.never))
        Picker("Security", selection: endpoint.security) {
            Text("SSL/TLS").tag(Security.tls)
            Text("STARTTLS").tag(Security.startTls)
        }
    }
}

/// Asks again for an account's password, after the server rejected the stored one.
struct PasswordView: View {
    @Environment(MailModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Password for \(account.email)")
                .font(.headline)
            Text("The server at \(account.imap.host) needs the password again. If you use two-step verification, enter an app password.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await model.updatePassword(account.id, password: password)
                            dismiss()
                        } catch {
                            self.error = CoreErrors.describe(error)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty || busy)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
