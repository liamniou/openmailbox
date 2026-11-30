# Open Mailbox for macOS

A native macOS version of [Open Mailbox](https://github.com/SoluceTechnologies/openmailbox), the open
source IMAP/SMTP mail client with no server in between.

The mobile app (React Native) sits on a mail engine written in Rust: storage (SQLite + FTS5), MIME,
IMAP, SMTP, autoconfiguration and the sync engine. The Mac app is built on the same engine, the
repository's [`core/`](../core): a SwiftUI app written for the Mac, using Swift bindings that uniffi
generates from the same `mail-ffi` facade the mobile app calls.

Everything below runs from this `macos/` directory.

## Features

- Three columns: mailboxes, conversations and the reader. A unified inbox, plus each account's
  standard folders (Inbox, Starred, Drafts, Sent, Archive, All Mail, Junk, Trash) and its other
  folders and labels behind a "More" row, with unread counts, sync status and a prompt when a
  password is needed
- Sign-in for Google, iCloud, OVHcloud, IONOS, Yahoo or any IMAP/SMTP account, with automatic
  server discovery and editable server settings
- Inbox categories (Primary, Transactions, Updates, Promotions, All Mail). Moving a sender to a
  category takes its past and future mail with it
- Filters: unread, flagged, to me, cc me, with attachments, date, account
- Offline full-text search, in all mailboxes or the current one, with matches highlighted
- Local-first actions: read, flag, archive, junk, move and delete apply at once and sync in the
  background. Moves can be undone for five seconds with the banner or ⌘Z
- Pinned conversations stay at the top of the lists (right-click > Pin). Pins are kept on this Mac
- Blocking a sender moves their mail, past and new, to Trash. The button is next to their address
  in a message; Settings > Blocked lists them. The block list is kept on this Mac
- The messages at the top of the list are downloaded in the background, so they open at once
  (without marking them as read), and so is new mail as it arrives. With remote images allowed,
  their images are downloaded too and kept on disk for a month (up to 300 MB), without cookies.
  Tracking pixels then report those messages as opened. It can be turned off in Settings > Reading
- A reader that runs no script from the message, keeps no cookies or cache, and blocks remote
  images until you allow them. Dark mode adapts messages written for a white page. Unsubscribe in
  one click
- Attachments open in their default app or can be saved. You can attach files from a panel or by
  dragging them in, up to 25 MB per message. Forwarding keeps the original's attachments
- Compose windows with address suggestions from past mail, reply / reply all / forward with the
  original quoted, a signature per account and a choice of sender account
- Menu bar commands and keyboard shortcuts, as in Mail (⌘N, ⌘R, ⇧⌘R, ⇧⌘F, ⇧⌘U, ⇧⌘L, ⌃⌘A, ⇧⌘J, ⌘⌫,
  ⇧⌘D to send)
- Notifications for new mail while the app runs, an unread count on the Dock icon, and the
  option to handle `mailto:` links as the default mail app
- Contact pictures from Gravatar or the sender's company website, cached for a month. You can turn
  them off
- Passwords are stored in the login keychain

Accounts sign in with a password (or an app password). The OAuth sign-in the mobile app offers for
Google and Microsoft is not in the Mac app yet.

## Build

Requirements: macOS 14 or later, and the Xcode Command Line Tools or Xcode (Swift 6). The build
scripts install Rust through rustup into `~/.cargo`, using the version pinned in
`../core/rust-toolchain.toml`.

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain none
scripts/build-core.sh          # Rust core → Frameworks/mail_ffiFFI.xcframework + Swift bindings
scripts/build-app.sh           # → build/Open Mailbox.app, universal (arm64 + x86_64)
scripts/build-app.sh --install # same, then copies it to /Applications
```

Run `scripts/build-core.sh` again after any change in `../core`. `--native --debug` builds only this
Mac's architecture, without optimisations, and much faster. During development, `swift run` also
works once the core is built.

The app is signed ad hoc. Set `SIGN_IDENTITY` (and `BUNDLE_ID`) to sign with a Developer ID.
Distributing it outside your own Mac also needs notarization.

## Tests

```bash
scripts/test.sh
```

Unit tests cover addresses, reply/forward prefill, `mailto:` parsing, the actions offered per
mailbox, provider detection and the reader page. The integration test drives the app model and the
real core against a local GreenMail server. It needs Java 17+ and Node 22+, but not Docker:

```bash
scripts/mail-server.sh start                        # IMAPS :3993, SMTPS :3465, alice@example.com / secret
scripts/build-core.sh --debug --native --test-ca     # trusts the server's local CA. Never ship it
OPENMAILBOX_TEST_SERVER=1 scripts/test.sh
scripts/mail-server.sh stop
scripts/build-core.sh                                # back to a normal core
```

`OPENMAILBOX_PROFILE=<name>` keeps a separate data directory and separate keychain items. The
integration test uses it, so it never touches your real mail.

## Layout

| Path | Content |
| --- | --- |
| `tools/uniffi-bindgen/` | The uniffi Swift generator, pinned to the core's uniffi version |
| `Sources/MailCore/` | Generated bindings (`mail_ffi.swift`, not committed) |
| `Sources/OpenMailbox/Model/` | `MailModel`: the only path to the core, its events, actions and undo; thread lists; ports of mobile logic |
| `Sources/OpenMailbox/Views/` | SwiftUI: sidebar, thread list, search, reader, compose, accounts, settings |
| `Sources/OpenMailbox/Services/` | Keychain, notifications, contact pictures |
| `scripts/` | Core, app, icon and test builds, and the local GreenMail test server (seed scripts and certificates in `../tools/mail-server`) |

Like the mobile app, the UI never reads the database. It asks the core and reloads when the core
reports a change (`CoreEvent`).

## Data

Mail is stored in `~/Library/Application Support/io.github.openmailbox.macos/mail`, and caches
(attachments opened, contact pictures) in `~/Library/Caches/io.github.openmailbox.macos`. Removing
an account deletes its local copy. The server keeps everything.

## License

The app is under the [Mozilla Public License 2.0](../LICENSE), like the mobile app. The Rust core in
`../core` is under the [Apache License 2.0](../core/LICENSE). The app icon and the demo mail data come
from the upstream project.
