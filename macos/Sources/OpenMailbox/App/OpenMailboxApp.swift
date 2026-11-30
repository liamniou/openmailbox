import AppKit
import MailCore
import SwiftUI

@main
struct OpenMailboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Open Mailbox", id: "main") {
            MainView()
                .environment(delegate.model)
                .frame(minWidth: 900, minHeight: 520)
        }
        .defaultSize(width: 1280, height: 800)
        .commands { MailMenuCommands(model: delegate.model) }

        WindowGroup("New Message", id: "compose", for: ComposeRequest.self) { $request in
            ComposeView(request: request ?? ComposeRequest())
                .environment(delegate.model)
        }
        .defaultSize(width: 760, height: 620)

        Settings {
            SettingsView()
                .environment(delegate.model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = MailModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Notifier.shared.start(model)
        Task {
            await model.boot()
            model.flushPendingCompose()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// `mailto:` links, once the app is the default mail reader.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let request = ComposeRequest(mailto: url) { model.compose(request) }
        }
    }
}

/// The actions of the focused mail window, for the menu bar.
struct MailCommands {
    var hasSelection: Bool
    var canArchive: Bool
    var canJunk: Bool
    var isJunk: Bool
    var unread: Bool
    var flagged: Bool
    var reply: () -> Void
    var replyAll: () -> Void
    var forward: () -> Void
    var delete: () -> Void
    var archive: () -> Void
    var junk: () -> Void
    var toggleRead: () -> Void
    var toggleFlag: () -> Void
    var find: () -> Void
}

private struct MailCommandsKey: FocusedValueKey {
    typealias Value = MailCommands
}

extension FocusedValues {
    var mailCommands: MailCommands? {
        get { self[MailCommandsKey.self] }
        set { self[MailCommandsKey.self] = newValue }
    }
}

struct MailMenuCommands: Commands {
    let model: MailModel
    @FocusedValue(\.mailCommands) private var commands
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Message") { openWindow(id: "compose", value: ComposeRequest()) }
                .keyboardShortcut("n")
        }
        CommandGroup(after: .textEditing) {
            Button("Find Messages") { commands?.find() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(commands == nil)
        }
        CommandMenu("Mailbox") {
            Button("Get All New Mail") { model.syncNow() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandMenu("Message") {
            let selected = commands?.hasSelection == true
            Button("Reply") { commands?.reply() }
                .keyboardShortcut("r")
                .disabled(!selected)
            Button("Reply All") { commands?.replyAll() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!selected)
            Button("Forward") { commands?.forward() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(!selected)
            Divider()
            Button(commands?.unread == true ? "Mark as Read" : "Mark as Unread") { commands?.toggleRead() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(!selected)
            Button(commands?.flagged == true ? "Unflag" : "Flag") { commands?.toggleFlag() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!selected)
            Divider()
            Button("Archive") { commands?.archive() }
                .keyboardShortcut("a", modifiers: [.command, .control])
                .disabled(!selected || commands?.canArchive != true)
            Button(commands?.isJunk == true ? "Not Junk" : "Move to Junk") { commands?.junk() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(!selected || (commands?.canJunk != true && commands?.isJunk != true))
            Button("Delete") { commands?.delete() }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(!selected)
        }
    }
}
