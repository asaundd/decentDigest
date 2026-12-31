#if canImport(SwiftData)
import Foundation
import SwiftData

/// Applies the reader's news filters to the items on this device. An item a filter hides keeps a record
/// in the reading history, so Feed statistics and the export can show it. Taking a filter away brings
/// its items back while they're still on the device.
public enum NewsFilters {
    /// A filter ready to use, with the feed it applies to (nil for every site).
    public struct Ready: Sendable {
        public var query: FilterQuery
        public var feedKey: String?

        public init(query: FilterQuery, feedKey: String?) {
            self.query = query
            self.feedKey = feedKey
        }
    }

    /// Hides or brings back items after new ones arrive or a filter changes. Only items the reader hasn't
    /// dealt with move: what they opened, saved, or marked read stays as they left it.
    /// - Parameter sourceID: one site, or nil for all of them.
    public static func apply(to sourceID: String? = nil, in context: ModelContext, now: Date = AppClock.now) {
        let filters = ((try? context.fetch(FetchDescriptor<NewsFilter>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []).compactMap { filter in
            // A search this build can't read hides nothing.
            (try? FilterQuery(filter.query)).map { Ready(query: $0, feedKey: filter.feedKey) }
        }
        let filteredRaw = ItemStatus.filtered.rawValue
        if filters.isEmpty, ((try? context.fetchCount(FetchDescriptor<ItemState>(predicate: #Predicate { $0.statusRaw == filteredRaw }))) ?? 0) == 0 {
            return
        }
        let newsRaw = SourceKind.news.rawValue
        let sources = ((try? context.fetch(FetchDescriptor<Source>(predicate: #Predicate { $0.kind == newsRaw }))) ?? [])
            .filter { sourceID == nil || $0.id == sourceID }
        for source in sources {
            let id = source.id
            let key = Following.key(for: source.feedURL)
            let applying = filters.filter { $0.feedKey == nil || $0.feedKey == key }
            let items = (try? context.fetch(FetchDescriptor<FeedItem>(predicate: #Predicate { $0.sourceID == id }))) ?? []
            guard !items.isEmpty else { continue }
            let records = (try? context.fetch(FetchDescriptor<ItemState>(predicate: #Predicate { $0.sourceID == id }))) ?? []
            let states = Dictionary(records.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
            for item in items {
                let state = states[item.itemID]
                guard state == nil || state?.status == .new || state?.status == .filtered else { continue }
                let match = applying.isEmpty ? nil : hiding(item.filterText, applying)
                if let match {
                    if let state, state.status == .filtered, state.filterQuery == match.source { continue }
                    let record = state ?? ItemState(itemID: item.itemID, sourceID: id)
                    if state == nil { context.insert(record) }
                    record.describe(item)
                    record.status = .filtered
                    record.filteredAt = record.filteredAt ?? now
                    record.filterQuery = match.source
                } else if let state, state.status == .filtered {
                    if state.firstShownAt == nil {
                        // Never on the list, so it arrives as new.
                        context.delete(state)
                    } else {
                        state.status = .new
                        state.filteredAt = nil
                        state.filterQuery = nil
                    }
                }
            }
        }
    }

    /// The first filter that hides an item.
    private static func hiding(_ text: FilterQuery.Text, _ filters: [Ready]) -> FilterQuery? {
        filters.first { $0.query.matches(text) }?.query
    }
}
#endif
