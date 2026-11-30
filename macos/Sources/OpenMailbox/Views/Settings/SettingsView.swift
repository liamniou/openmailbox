import MailCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            AccountsSettings()
                .tabItem { Label("Accounts", systemImage: "at") }
            ReadingSettings()
                .tabItem { Label("Reading", systemImage: "eyeglasses") }
            NotificationSettings()
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
            BlockedSendersSettings()
                .tabItem { Label("Blocked", systemImage: "hand.raised") }
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 640, height: 460)
    }
}

private struct AccountsSettings: View {
    @Environment(MailModel.self) private var model
    @State private var selection: String?
    @State private var adding = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.accounts) { account in
                        HStack(spacing: 8) {
                            Circle().fill(Palette.account(account.color)).frame(width: 8, height: 8)
                            VStack(alignment: .leading) {
                                Text(account.displayName.isEmpty ? account.email : account.displayName)
                                Text(MailProvider.name(forHost: account.imap.host))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(account.id)
                        .contextMenu {
                            let index = model.accounts.firstIndex { $0.id == account.id } ?? 0
                            Button("Move Up") { model.moveAccounts(from: [index], to: index - 1) }
                                .disabled(index == 0)
                            Button("Move Down") { model.moveAccounts(from: [index], to: index + 2) }
                                .disabled(index == model.accounts.count - 1)
                        }
                    }
                    .onMove { model.moveAccounts(from: $0, to: $1) }
                }
                Divider()
                HStack {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("Add an account")
                    Spacer()
                    Text("Drag to reorder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(6)
            }
            .frame(width: 200)
            Divider()
            if let id = selection, let account = model.account(id) {
                AccountDetail(account: account)
                    .id(account.id)
            } else {
                ContentUnavailableView("No Account Selected", systemImage: "at")
            }
        }
        .onAppear { if selection == nil { selection = model.accounts.first?.id } }
        .sheet(isPresented: $adding) { AddAccountView() }
    }
}

private struct AccountDetail: View {
    @Environment(MailModel.self) private var model
    let account: Account
    @State private var name = ""
    @State private var signature = ""
    @State private var changingPassword = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Email", value: account.email)
                TextField("Name", text: $name)
                    .onSubmit(rename)
                LabeledContent("Status") { status }
            }
            Section("Signature") {
                TextEditor(text: $signature)
                    .font(.body)
                    .frame(minHeight: 70)
                    .onChange(of: signature) { Signatures.set(signature, for: account.id) }
            }
            Section("Servers") {
                LabeledContent("Provider", value: MailProvider.name(forHost: account.imap.host))
                LabeledContent("Incoming (IMAP)", value: describe(account.imap))
                LabeledContent("Outgoing (SMTP)", value: describe(account.smtp))
                LabeledContent("User name", value: account.username)
            }
            Section {
                HStack {
                    Button("Get New Mail") { model.syncNow(account.id) }
                    Button("Change Password…") { changingPassword = true }
                    Spacer()
                    Button("Remove Account…", role: .destructive) { confirmRemove = true }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            name = account.displayName
            signature = Signatures.get(account.id)
        }
        .onDisappear(perform: rename)
        .sheet(isPresented: $changingPassword) { PasswordView(account: account) }
        .confirmationDialog("Remove \(account.email)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                Task {
                    do { try await model.remove(account.id) } catch {
                        model.alert = AlertMessage(title: "Could not remove the account", message: CoreErrors.describe(error))
                    }
                }
            }
        } message: {
            Text("Its messages are deleted from this Mac. They stay on the server.")
        }
    }

    @ViewBuilder
    private var status: some View {
        if model.authRequired.contains(account.id) {
            Label("Password needed", systemImage: "key.fill").foregroundStyle(.orange)
        } else {
            switch model.syncStatus[account.id] {
            case .syncing: Label("Syncing…", systemImage: "arrow.triangle.2.circlepath")
            case let .failed(_, message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            case .offline: Label("Offline", systemImage: "wifi.slash")
            case let .idle(lastSyncedAt?):
                Text("Up to date, \(Date(timeIntervalSince1970: lastSyncedAt / 1000).formatted(.relative(presentation: .named)))")
            default: Text("Up to date")
            }
        }
    }

    private func describe(_ endpoint: ServerEndpoint) -> String {
        "\(endpoint.host):\(endpoint.port) · \(endpoint.security == .tls ? "SSL/TLS" : "STARTTLS")"
    }

    private func rename() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != account.displayName else { return }
        Task { try? await model.rename(account.id, to: trimmed) }
    }
}

private struct ReadingSettings: View {
    @AppStorage(Preferences.allowRemoteImages) private var allowRemoteImages = false
    @AppStorage(Preferences.contactPictures) private var contactPictures = true
    @AppStorage(Preferences.showAvatarsInList) private var showAvatarsInList = true
    @AppStorage(Preferences.markReadOnOpen) private var markReadOnOpen = true
    @AppStorage(Preferences.prefetchBodies) private var prefetchBodies = true

    var body: some View {
        Form {
            Section {
                Toggle("Load remote images", isOn: $allowRemoteImages)
                Text("Remote images tell the sender when and where you read their message. When off, each message offers to load them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show contact pictures", isOn: $contactPictures)
                Text("Pictures come from Gravatar, else the website of the sender's company. Those services learn which addresses you correspond with. They are fetched once a month per address.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Show pictures in the message list", isOn: $showAvatarsInList)
            }
            Section {
                Toggle("Mark conversations as read when opened", isOn: $markReadOnOpen)
                Toggle("Download messages in the background", isOn: $prefetchBodies)
                Text("Messages at the top of the list and new mail are downloaded ahead, so they open at once. With remote images loaded, their images are downloaded too, so tracking pixels report those messages as opened. Turn this off on a slow or metered connection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct NotificationSettings: View {
    @Environment(MailModel.self) private var model
    @AppStorage(Preferences.notifications) private var notifications = true
    @AppStorage(Preferences.dockBadge) private var dockBadge = true

    var body: some View {
        Form {
            Section {
                Toggle("Notify me of new messages", isOn: $notifications)
                    .onChange(of: notifications) { if notifications { Notifier.shared.requestAuthorization() } }
                Text("Open Mailbox stays connected to your servers while it runs, so notifications arrive when the app is in the background. Quitting it stops them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Show the unread count on the Dock icon", isOn: $dockBadge)
                    .onChange(of: dockBadge) { model.updateDockBadge() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct BlockedSendersSettings: View {
    @Environment(MailModel.self) private var model

    var body: some View {
        Form {
            Section {
                if model.blockedSenders.isEmpty {
                    Text("No blocked senders")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.blockedSenders.sorted(), id: \.self) { sender in
                        HStack {
                            Text(sender)
                            Spacer()
                            Button("Unblock") { model.unblock(sender) }
                        }
                    }
                }
            } footer: {
                Text("Mail from blocked senders goes to Trash. Unblocking leaves the mail already in Trash where it is. To block someone, use the button next to their address in a message.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct GeneralSettings: View {
    @State private var isDefault = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Default mail app") {
                    if isDefault {
                        Text("Open Mailbox")
                    } else {
                        Button("Make Open Mailbox the Default") { makeDefault() }
                            .disabled(!AppInfo.isBundled)
                    }
                }
                Text("Email links (mailto:) in other apps then open a new message here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("Mail data") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppInfo.dataDirectory]) }
                }
                Link("Open Mailbox on GitHub", destination: URL(string: "https://github.com/SoluceTechnologies/openmailbox")!)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "mailto:someone@example.com")!)
        isDefault = current?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    private func makeDefault() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { _ in
            Task { @MainActor in refresh() }
        }
    }
}
