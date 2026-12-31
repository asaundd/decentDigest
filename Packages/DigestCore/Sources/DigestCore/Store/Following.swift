#if canImport(SwiftData)
import Foundation
import SwiftData

/// Follows and unfollows sites and shows from the UI. A new source is fetched on the next refresh.
@MainActor
public enum Following {
    /// What to follow: a site's or show's feed, with what the page shows for it.
    public struct Feed: Sendable, Hashable {
        public var kind: SourceKind
        public var feedURL: String
        public var title: String
        public var siteURL: String?
        public var category: String?
        /// A show's Apple Podcasts id.
        public var appleID: String?

        public init(kind: SourceKind, feedURL: String, title: String, siteURL: String? = nil, category: String? = nil, appleID: String? = nil) {
            self.kind = kind
            self.feedURL = feedURL
            self.title = title
            self.siteURL = siteURL
            self.category = category
            self.appleID = appleID
        }
    }

    /// True when the feed is followed. Addresses match by `key(for:)`.
    public static func isFollowing(_ feedURL: String, in sources: [Source]) -> Bool {
        let wanted = key(for: feedURL)
        return sources.contains { key(for: $0.feedURL) == wanted }
    }

    /// - Parameter id: the source's earlier id, to pick up its reading history where it left off.
    public static func follow(_ feed: Feed, id: String? = nil, in context: ModelContext) {
        let wanted = key(for: feed.feedURL)
        let kind = feed.kind.rawValue
        let existing = (try? context.fetch(FetchDescriptor<Source>(predicate: #Predicate { $0.kind == kind }))) ?? []
        guard !existing.contains(where: { key(for: $0.feedURL) == wanted }) else { return }
        let source = Source(
            kind: feed.kind,
            feedURL: feed.feedURL,
            siteURL: feed.siteURL,
            title: feed.title,
            category: feed.category,
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1,
            appleID: feed.appleID
        )
        if let id { source.id = id }
        context.insert(source)
        try? context.save()
    }

    /// Stops following a feed. Its cached items go; what the reader did with them stays in the history.
    public static func unfollow(_ feedURL: String, kind: SourceKind, in context: ModelContext) {
        let wanted = key(for: feedURL)
        let kindRaw = kind.rawValue
        let sources = (try? context.fetch(FetchDescriptor<Source>(predicate: #Predicate { $0.kind == kindRaw }))) ?? []
        for source in sources where key(for: source.feedURL) == wanted {
            let sourceID = source.id
            let items = (try? context.fetch(FetchDescriptor<FeedItem>(predicate: #Predicate { $0.sourceID == sourceID }))) ?? []
            for item in items { context.delete(item) }
            let fetches = (try? context.fetch(FetchDescriptor<FetchState>(predicate: #Predicate { $0.sourceID == sourceID }))) ?? []
            for fetch in fetches { context.delete(fetch) }
            let counts = (try? context.fetch(FetchDescriptor<PostCount>(predicate: #Predicate { $0.sourceID == sourceID }))) ?? []
            for count in counts { context.delete(count) }
            // The history outlives the source, so it keeps the name.
            for state in (try? context.fetch(FetchDescriptor<ItemState>(predicate: #Predicate { $0.sourceID == sourceID }))) ?? [] {
                state.sourceTitle = source.title
            }
            context.delete(source)
        }
        try? context.save()
    }

    /// A feed address compared without its scheme, "www." or a trailing slash (`ItemID.key`).
    nonisolated public static func key(for feedURL: String) -> String {
        ItemID.key(for: feedURL)
    }
}
#endif
