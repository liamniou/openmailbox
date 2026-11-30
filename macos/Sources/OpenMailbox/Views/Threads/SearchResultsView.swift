import MailCore
import SwiftUI

struct SearchResultsView: View {
    @Environment(MailModel.self) private var model
    let query: String
    let item: SidebarItem
    @Binding var selection: Set<ThreadRef>
    @State private var everywhere = true
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @State private var error: String?

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    /// One row per conversation: the best match of each.
    private var rows: [SearchHit] {
        var seen = Set<String>()
        return hits.filter { seen.insert("\($0.mailboxId):\($0.email.threadId)").inserted }
    }

    var body: some View {
        List(selection: $selection) {
            ForEach(rows, id: \.email.id) { hit in
                SearchRow(hit: hit, terms: terms)
                    .tag(ThreadRef(mailboxId: hit.mailboxId, threadId: hit.email.threadId, accountId: hit.email.accountId))
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Search in", selection: $everywhere) {
                Text("All Mailboxes").tag(true)
                Text(model.title(of: item)).tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .overlay {
            if searching && hits.isEmpty {
                ProgressView()
            } else if let error {
                ContentUnavailableView("Search failed", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if !searching && hits.isEmpty {
                ContentUnavailableView.search(text: trimmed)
            }
        }
        .task(id: "\(trimmed)|\(everywhere)|\(model.revision)") {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            do {
                let result = try await model.search(trimmed, mailboxIds: everywhere ? [] : model.mailboxIds(of: item))
                guard !Task.isCancelled else { return }
                hits = result
                error = nil
            } catch {
                self.error = CoreErrors.describe(error)
            }
        }
    }

    private var terms: [String] {
        trimmed.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count > 1 }
    }
}

private struct SearchRow: View {
    @Environment(MailModel.self) private var model
    let hit: SearchHit
    let terms: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(highlighted(Addresses.displayName(hit.email.from.first)))
                    .fontWeight(hit.email.isSeen ? .regular : .semibold)
                    .lineLimit(1)
                Spacer()
                Text(Dates.short(hit.email.receivedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(highlighted(hit.email.subject ?? "(no subject)"))
                .font(.callout)
                .lineLimit(1)
            if let preview = hit.email.preview {
                Text(highlighted(preview))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let mailbox = model.mailbox(hit.mailboxId) {
                Label(MailboxPresentation.name(mailbox), systemImage: MailboxPresentation.symbol(mailbox))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
    }

    private func highlighted(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        for term in terms {
            var searchRange = attributed.startIndex..<attributed.endIndex
            while let range = attributed[searchRange].range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                attributed[range].backgroundColor = .yellow.opacity(0.45)
                searchRange = range.upperBound..<attributed.endIndex
            }
        }
        return attributed
    }
}
