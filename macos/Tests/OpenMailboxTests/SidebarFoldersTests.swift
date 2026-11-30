import MailCore
import Testing
@testable import OpenMailbox

@Suite struct SidebarFoldersTests {
    private func mailbox(_ id: String, _ name: String, role: MailboxRole? = nil, parent: String? = nil, depth: UInt32 = 0,
                         selectable: Bool = true, unread: UInt32 = 0) -> Mailbox {
        Mailbox(id: id, accountId: "a", name: name, depth: depth, parentId: parent, role: role, selectable: selectable,
                totalCount: 0, unreadCount: unread)
    }

    /// Gmail: system folders under "[Gmail]", labels at the top, as the core lists them.
    private var gmail: [Mailbox] {
        [
            mailbox("1", "Travel", unread: 2),
            mailbox("2", "INBOX", role: .inbox),
            mailbox("3", "Notes"),
            mailbox("4", "[Gmail]", selectable: false),
            mailbox("5", "All Mail", role: .all, parent: "4", depth: 1),
            mailbox("6", "Drafts", role: .drafts, parent: "4", depth: 1),
            mailbox("7", "Important", parent: "4", depth: 1),
            mailbox("8", "Sent Mail", role: .sent, parent: "4", depth: 1),
            mailbox("9", "Spam", role: .junk, parent: "4", depth: 1, unread: 60),
            mailbox("10", "Starred", role: .flagged, parent: "4", depth: 1),
            mailbox("11", "Trash", role: .trash, parent: "4", depth: 1),
            mailbox("12", "Flights", parent: "1", depth: 1, unread: 1),
        ]
    }

    @Test func standardFoldersComeFirstAtOneLevelInMailsOrder() {
        #expect(SidebarFolders.main(gmail).map(\.name) == ["INBOX", "Starred", "Drafts", "Sent Mail", "All Mail", "Spam", "Trash"])
    }

    @Test func labelsGoUnderMoreAsATree() {
        let more = SidebarFolders.more(gmail)
        #expect(more.map(\.mailbox.name) == ["Travel", "Notes", "[Gmail]", "Important", "Flights"])
        #expect(more.map(\.depth) == [0, 0, 0, 1, 1])
        #expect(more.first { $0.mailbox.name == "Travel" }?.isParent == true)
        // Spam's 60 unread are on Junk, not on "More".
        #expect(SidebarFolders.hiddenBadge(more) == 3)
    }

    @Test func aGroupLeftEmptyIsDropped() {
        let more = SidebarFolders.more(gmail.filter { $0.name != "Important" })
        #expect(!more.contains { $0.mailbox.name == "[Gmail]" })
    }

    @Test func foldersUnderTheInboxMoveUpALevel() {
        let dovecot = [
            mailbox("1", "INBOX", role: .inbox),
            mailbox("2", "Drafts", role: .drafts, parent: "1", depth: 1),
            mailbox("3", "Epidemic", parent: "1", depth: 1),
            mailbox("4", "Permit", parent: "3", depth: 2),
        ]
        #expect(SidebarFolders.main(dovecot).map(\.name) == ["INBOX", "Drafts"])
        #expect(SidebarFolders.more(dovecot).map(\.depth) == [0, 1])
    }

    @Test func collapsedFoldersHideTheirChildren() {
        let visible = SidebarFolders.visible(SidebarFolders.more(gmail), collapsed: ["1"])
        #expect(visible.map(\.mailbox.name) == ["Travel", "Notes", "[Gmail]", "Important"])
    }
}
