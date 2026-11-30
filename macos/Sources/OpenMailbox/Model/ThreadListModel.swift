import Foundation
import MailCore
import Observation

struct ListQuery: Equatable {
    var item: SidebarItem
    var filter: ThreadFilter
    var category: MailCategory?
}

extension ThreadFilter {
    static let none = ThreadFilter(unread: false, flagged: false, toMe: false, ccMe: false, withAttachment: false, since: nil, accountIds: [], keepThreadIds: [])

    var isActive: Bool { unread || flagged || toMe || ccMe || withAttachment || since != nil || !accountIds.isEmpty }
}

@MainActor @Observable
final class ThreadListModel {
    static let pageSize: UInt32 = 50

    private(set) var threads: [ThreadSummary] = []
    private(set) var nextCursor: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var loadedQuery: ListQuery?
    private(set) var error: String?

    @ObservationIgnored private var generation = 0

    func summary(for ref: ThreadRef) -> ThreadSummary? {
        threads.first { $0.key == ref.key }
    }

    /// Loads the first page of a new query, or reloads as many threads as are shown for the same one,
    /// so that a refresh does not lose the scroll position. `keep` stays listed despite the filter.
    func load(_ query: ListQuery, model: MailModel, keep: [String]) async {
        let sameQuery = loadedQuery == query
        generation += 1
        let current = generation
        if !sameQuery {
            isLoading = true
            nextCursor = nil
        }
        var filter = query.filter
        filter.keepThreadIds = keep
        let limit = sameQuery ? min(max(UInt32(threads.count), Self.pageSize), 1000) : Self.pageSize
        do {
            let page = try await model.threads(query.item, filter: filter, category: query.category, cursor: nil, limit: limit)
            guard current == generation else { return }
            threads = page.threads
            nextCursor = page.nextCursor
            loadedQuery = query
            error = nil
        } catch {
            guard current == generation else { return }
            if !sameQuery { threads = [] }
            self.error = CoreErrors.describe(error)
            loadedQuery = query
        }
        isLoading = false
    }

    func loadMore(model: MailModel, keep: [String]) async {
        guard let query = loadedQuery, let cursor = nextCursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let current = generation
        var filter = query.filter
        filter.keepThreadIds = keep
        guard let page = try? await model.threads(query.item, filter: filter, category: query.category, cursor: cursor, limit: Self.pageSize),
              current == generation else { return }
        let known = Set(threads.map(\.key))
        threads.append(contentsOf: page.threads.filter { !known.contains($0.key) })
        nextCursor = page.nextCursor
    }
}
