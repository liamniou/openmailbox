import Foundation
import MailCore
import Testing
@testable import OpenMailbox

@Suite struct AddressesTests {
    @Test func parsesNamedQuotedAndBareAddresses() {
        let parsed = Addresses.parse(#"Alice Martin <alice@example.com>, "Martin, Bob" <bob@example.com>; carol@example.com"#)
        #expect(parsed == [
            Address(name: "Alice Martin", email: "alice@example.com"),
            Address(name: "Martin, Bob", email: "bob@example.com"),
            Address(name: nil, email: "carol@example.com"),
        ])
    }

    @Test func formatsBackToWhatItParses() {
        let addresses = [Address(name: "Martin, Bob", email: "bob@example.com"), Address(name: nil, email: "c@example.com")]
        #expect(Addresses.parse(Addresses.format(addresses)) == addresses)
    }

    @Test func validatesAddresses() {
        #expect(Addresses.isEmail("a.b+c@sub.example.co.uk"))
        #expect(!Addresses.isEmail("alice@localhost"))
        #expect(!Addresses.isEmail("not an address"))
    }

    @Test func findsTheOrganizationDomain() {
        #expect(Addresses.organizationDomain("mail.example.co.uk") == "example.co.uk")
        #expect(Addresses.organizationDomain("imap.mail.me.com") == "me.com")
        #expect(Addresses.organizationDomain("example.com") == "example.com")
    }

    @Test func initials() {
        #expect(Addresses.initials(Address(name: "Alice Martin", email: "a@x.com")) == "AM")
        #expect(Addresses.initials(Address(name: nil, email: "bob@x.com")) == "BX")
    }
}

@Suite struct PrefillTests {
    private func email(from: [Address], to: [Address], cc: [Address] = [], subject: String = "Lunch") -> EmailSummary {
        EmailSummary(id: "1", accountId: "acc", threadId: "t", subject: subject, from: from, to: to, cc: cc, preview: nil,
                     receivedAt: 0, isSeen: true, isFlagged: false, isAnswered: false, hasAttachment: false, originalSender: nil)
    }

    private let me = Address(name: "Me", email: "me@example.com")
    private let alice = Address(name: "Alice", email: "alice@example.com")
    private let bob = Address(name: "Bob", email: "bob@example.com")
    private let carol = Address(name: "Carol", email: "carol@example.com")

    @Test func keepsAnExistingReplyPrefix() {
        #expect(Prefill.prefixed("Lunch", forward: false) == "Re: Lunch")
        #expect(Prefill.prefixed("RE: Lunch", forward: false) == "RE: Lunch")
        #expect(Prefill.prefixed("AW: Lunch", forward: false) == "AW: Lunch")
        #expect(Prefill.prefixed("Fwd: Lunch", forward: true) == "Fwd: Lunch")
        #expect(Prefill.prefixed("TR: Lunch", forward: true) == "TR: Lunch")
    }

    @Test func repliesToTheSender() {
        let prefill = Prefill.make(mode: .reply, email: email(from: [alice], to: [me, bob], cc: [carol]), ownAddresses: [me.email], formattedDate: "today")
        #expect(prefill.to == [alice])
        #expect(prefill.cc.isEmpty)
        #expect(prefill.subject == "Re: Lunch")
        #expect(prefill.attribution == "On today, Alice wrote:")
    }

    @Test func replyAllLeavesMyselfOut() {
        let prefill = Prefill.make(mode: .replyAll, email: email(from: [alice], to: [me, bob], cc: [carol, me]), ownAddresses: [me.email], formattedDate: "today")
        #expect(prefill.to == [alice, bob])
        #expect(prefill.cc == [carol])
    }

    @Test func replyingToMyOwnMessageWritesToItsRecipients() {
        let prefill = Prefill.make(mode: .reply, email: email(from: [me], to: [alice]), ownAddresses: [me.email], formattedDate: "today")
        #expect(prefill.to == [alice])
    }

    @Test func forwardHasNoRecipients() {
        let prefill = Prefill.make(mode: .forward, email: email(from: [alice], to: [me]), ownAddresses: [me.email], formattedDate: "today")
        #expect(prefill.to.isEmpty)
        #expect(prefill.subject == "Fwd: Lunch")
        #expect(prefill.attribution.contains("From: Alice <alice@example.com>"))
    }

    @Test func quotesTheOriginalText() {
        #expect(Prefill.quote("Hello\n> earlier\n\n") == "> Hello\n>> earlier")
        let text = Prefill.bodyText(mode: .reply, written: "Sure", attribution: "On today, Alice wrote:", original: "Lunch?")
        #expect(text == "Sure\n\nOn today, Alice wrote:\n> Lunch?")
    }

    @Test func htmlEscapesWhatIWroteAndLinksURLs() {
        let html = Prefill.bodyHTML(mode: .new, written: "<b> see https://example.com", attribution: "", originalHTML: "")
        #expect(html.contains("&lt;b&gt;"))
        #expect(html.contains(#"<a href="https://example.com">https://example.com</a>"#))
    }
}

@Suite struct ComposeRequestTests {
    @Test func readsMailtoLinks() throws {
        let request = try #require(ComposeRequest(mailto: URL(string: "mailto:alice@example.com?subject=Hi%20there&cc=bob@example.com&body=Line%201")!))
        #expect(request.to == "alice@example.com")
        #expect(request.subject == "Hi there")
        #expect(request.cc == "bob@example.com")
        #expect(request.body == "Line 1")
        #expect(ComposeRequest(mailto: URL(string: "https://example.com")!) == nil)
    }
}

@Suite struct ThreadActionTests {
    @Test func inboxOffersArchiveJunkAndCategories() {
        let context = ThreadActionContext(role: .inbox, accountRoles: [.inbox, .archive, .junk, .trash], flagged: false, unread: true)
        #expect(context.canArchive)
        #expect(context.canMarkJunk)
        #expect(context.canCategorize)
        #expect(!context.canMoveToInbox)
        #expect(!context.deletesForGood)
    }

    @Test func trashMovesBackAndDeletesForGood() {
        let context = ThreadActionContext(role: .trash, accountRoles: [.inbox, .archive, .junk, .trash], flagged: false, unread: false)
        #expect(context.canMoveToInbox)
        #expect(!context.canArchive)
        #expect(!context.canMarkJunk)
        #expect(context.deletesForGood)
    }

    @Test func withoutTrashDeletingIsForGood() {
        let context = ThreadActionContext(role: nil, accountRoles: [.inbox], flagged: false, unread: false)
        #expect(context.deletesForGood)
        #expect(!context.canArchive)
    }

    @Test func gmailAllMailCountsAsArchive() {
        let context = ThreadActionContext(role: .inbox, accountRoles: [.inbox, .all], flagged: false, unread: false)
        #expect(context.canArchive)
    }
}

@Suite struct PinsAndBlocksTests {
    private func email(from: String) -> EmailSummary {
        EmailSummary(id: "e", accountId: "acc", threadId: "t", subject: nil, from: [Address(name: nil, email: from)], to: [], cc: [],
                     preview: nil, receivedAt: 0, isSeen: true, isFlagged: false, isAnswered: false, hasAttachment: false, originalSender: nil)
    }

    private func thread(_ id: String) -> ThreadSummary {
        ThreadSummary(key: "inbox:\(id)", threadId: id, mailboxId: "inbox", accountId: "acc", latest: email(from: "a@example.com"),
                      messageCount: 1, unreadCount: 0, isFlagged: false, hasAttachment: false, lastReceivedAt: 0, category: .primary)
    }

    @Test func pinnedConversationsComeFirstInTheirOrder() {
        let threads = ["a", "b", "c", "d"].map(thread)
        #expect(Pins.pinnedFirst(threads, pinned: ["d", "b"]).map(\.threadId) == ["b", "d", "a", "c"])
    }

    @Test func blockedSendersMatchWhateverTheCase() {
        let blocked: Set = [BlockedSenders.normalize(" Auto-Confirm@Amazon.se ")]
        #expect(BlockedSenders.isFrom(email(from: "auto-confirm@amazon.SE"), blocked))
        #expect(!BlockedSenders.isFrom(email(from: "orders@amazon.se"), blocked))
    }
}

@Suite struct RemoteImagesTests {
    @Test func rewritesImageAddressesAndLeavesLinks() {
        let html = #"<a href="https://shop.example/x">Shop</a><img alt="" src="https://cdn.example/a.png?x=1&amp;y=2"><td background='http://cdn.example/bg.jpg'>"#
        let rewritten = RemoteImages.rewrite(html)
        #expect(rewritten.contains(#"href="https://shop.example/x""#))
        #expect(!rewritten.contains("cdn.example"))
        #expect(RemoteImages.urls(in: html).map(\.absoluteString) == ["https://cdn.example/a.png?x=1&y=2", "http://cdn.example/bg.jpg"])
    }

    @Test func cachedAddressesLeadBackToTheImage() throws {
        let url = try #require(URL(string: "https://cdn.example/a b.png?x=1&y=2".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!))
        #expect(RemoteImages.original(from: RemoteImages.cached(url)) == url)
        #expect(RemoteImages.original(from: URL(string: "\(RemoteImages.scheme)://image/Zm9vOmJhcg")!) == nil)
    }
}

@Suite struct AccountOrderTests {
    private func account(_ id: String) -> Account {
        Account(id: id, email: "\(id)@example.com", displayName: "", username: "", smtpUsername: nil, imap: ServerEndpoint(host: "", port: 993, security: .tls),
                smtp: ServerEndpoint(host: "", port: 465, security: .tls), color: 0, authentication: .password)
    }

    @Test func followsTheChosenOrderWithNewAccountsLast() {
        let listed = ["a", "b", "c", "d"].map(account)
        #expect(MailModel.ordered(listed, by: ["c", "a", "gone"]).map(\.id) == ["c", "a", "b", "d"])
        #expect(MailModel.ordered(listed, by: []).map(\.id) == ["a", "b", "c", "d"])
    }
}

@Suite struct HiddenAccountsTests {
    @Test func allInboxesLeavesHiddenAccountsOut() {
        let all = ["a", "b", "c"]
        #expect(MailModel.unifiedAccountIds(chosen: [], all: all, hidden: []) == [])
        #expect(MailModel.unifiedAccountIds(chosen: [], all: all, hidden: ["b"]) == ["a", "c"])
        #expect(MailModel.unifiedAccountIds(chosen: ["b", "c"], all: all, hidden: ["b"]) == ["c"])
    }

    @Test func hidingEveryAccountShowsNothingRatherThanEverything() {
        #expect(MailModel.unifiedAccountIds(chosen: [], all: ["a"], hidden: ["a"]) == ["none"])
    }
}

@Suite struct ProviderTests {
    @Test func recognisesProvidersFromTheirHosts() {
        #expect(MailProvider.name(forHost: "imap.gmail.com") == "Google")
        #expect(MailProvider.name(forHost: "pro1.mail.ovh.net") == "OVHcloud Email Pro")
        #expect(MailProvider.name(forHost: "ssl0.ovh.net") == "OVHcloud MX Plan")
        #expect(MailProvider.name(forHost: "mail.example.org") == "example.org")
        #expect(MailProvider.forAddress("someone@icloud.com")?.kind == .icloud)
    }
}
