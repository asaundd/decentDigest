#if canImport(SwiftData)
import Foundation
import SwiftData

// CloudKit rules for every model here: each property optional or defaulted, no unique
// constraints, no relationships (models link by id strings). Once the schema is in
// production, fields can be added but never renamed or removed.

// MARK: Synced through the user's private iCloud

/// A feed the reader follows.
@Model
public final class Source {
    public var id: String = UUID().uuidString
    /// "news" or "podcast".
    public var kind: String = SourceKind.news.rawValue
    public var feedURL: String = ""
    public var siteURL: String?
    public var title: String = ""
    public var category: String?
    public var addedAt: Date = Date.now
    public var sortOrder: Int = 0
    /// A podcast's Apple Podcasts id, so Open ↗ can open its episodes in the Podcasts app.
    public var appleID: String?

    public init(kind: SourceKind = .news, feedURL: String, siteURL: String? = nil, title: String, category: String? = nil, sortOrder: Int = 0, appleID: String? = nil) {
        self.kind = kind.rawValue
        self.appleID = appleID
        self.feedURL = feedURL
        self.siteURL = siteURL
        self.title = title
        self.category = category
        self.sortOrder = sortOrder
    }
}

public enum SourceKind: String, Sendable, CaseIterable {
    case news, podcast
}

/// An article's web address; only http and https links are opened.
public enum WebLink {
    public static func url(_ link: String?) -> URL? {
        guard let url = link.flatMap(URL.init(string:)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

/// What the reader did with one item. This is the reading history; it outlives the cached item.
@Model
public final class ItemState {
    public var itemID: String = ""
    public var sourceID: String = ""
    public var statusRaw: String = ItemStatus.new.rawValue
    public var firstShownAt: Date?
    /// When the reader first opened the item's card (or went further).
    public var openedAt: Date?
    /// When the reader first went past the card: the panel (Read full post, Read excerpt or Read
    /// notes), the site, or the episode in Podcasts. Nil with `openedAt` set means the card only;
    /// both nil with `resolvedAt` set means marked read or cleared without opening.
    public var readInDepthAt: Date?
    /// When the item left the digest (read, saved, ignored, or marked in earlier builds).
    public var resolvedAt: Date?

    /// When the reader saved it. Stays once the item is read from Saved.
    public var savedAt: Date?
    /// When Clear all took it off the list, which says nothing about interest.
    public var clearedAt: Date?
    /// When a news filter hid it, and that filter's words. Both nil once no filter matches.
    public var filteredAt: Date?
    public var filterQuery: String?
    // What the item was, so the history still makes sense, and can be exported, after the cached
    // item expires. The full post is never kept here. Nil in records from earlier builds.
    public var title: String?
    public var link: String?
    /// The start of the summary, at most `summaryLimit` characters.
    public var summary: String?
    public var publishedAt: Date?
    /// The site's or show's name, set when the reader unfollows it. Until then its `Source` has it.
    public var sourceTitle: String?

    public static let summaryLimit = 300

    /// Fills in what the item was, if the record doesn't say yet. Returns true when it changed.
    @discardableResult
    public func describe(_ item: FeedItem) -> Bool {
        guard title == nil else { return false }
        title = item.title
        link = item.link
        summary = item.summary.map { PostKind.clipForRow($0, limit: Self.summaryLimit) }
        publishedAt = item.publishedAt
        return true
    }

    public var status: ItemStatus {
        get { ItemStatus(rawValue: statusRaw) ?? .new }
        set { statusRaw = newValue.rawValue }
    }

    public init(itemID: String, sourceID: String, status: ItemStatus = .new, firstShownAt: Date? = nil) {
        self.itemID = itemID
        self.sourceID = sourceID
        self.statusRaw = status.rawValue
        self.firstShownAt = firstShownAt
    }
}

/// A headline or episode saved for later. Keeps what Saved needs to show it after the cached item
/// expires; the full post is not synced.
@Model
public final class SavedItem {
    public var itemID: String = ""
    public var sourceID: String = ""
    public var sourceTitle: String = ""
    public var title: String = ""
    public var link: String?
    public var summary: String?
    public var author: String?
    public var publishedAt: Date = Date.now
    public var savedAt: Date = Date.now
    /// "news" or "podcast".
    public var kind: String = SourceKind.news.rawValue
    /// An episode's length.
    public var durationSeconds: Int?
    /// An episode's guid from its feed, to find it in Apple Podcasts.
    public var guid: String?

    public init(itemID: String, sourceID: String, sourceTitle: String, title: String, link: String?, summary: String?, author: String?, publishedAt: Date, savedAt: Date = .now, kind: SourceKind = .news, durationSeconds: Int? = nil, guid: String? = nil) {
        self.kind = kind.rawValue
        self.durationSeconds = durationSeconds
        self.guid = guid
        self.itemID = itemID
        self.sourceID = sourceID
        self.sourceTitle = sourceTitle
        self.title = title
        self.link = link
        self.summary = summary
        self.author = author
        self.publishedAt = publishedAt
        self.savedAt = savedAt
    }

    public var linkURL: URL? { WebLink.url(link) }
    public var isEpisode: Bool { kind == SourceKind.podcast.rawValue }
}

/// A search that hides news items, from Settings › News filters.
@Model
public final class NewsFilter {
    public var id: String = UUID().uuidString
    /// The search as typed, in `FilterQuery`'s language.
    public var query: String = ""
    /// The one feed it applies to, as its address's key (`ItemID.key`), so it outlives unfollowing and
    /// following again. Nil applies to every site.
    public var feedKey: String?
    public var createdAt: Date = Date.now

    public init(query: String, feedKey: String? = nil, createdAt: Date = .now) {
        self.query = query
        self.feedKey = feedKey
        self.createdAt = createdAt
    }
}

// MARK: Kept on this device only

/// How many items one feed posted on one day, for Settings › Feed statistics. Each device counts for
/// itself: every device fetches every feed, so synced counts would double.
@Model
public final class PostCount {
    public var sourceID: String = ""
    /// The start of the day the items came out.
    public var day: Date = Date.distantPast
    public var count: Int = 0

    public init(sourceID: String, day: Date, count: Int = 0) {
        self.sourceID = sourceID
        self.day = day
        self.count = count
    }
}

/// A fetched headline or episode. Rebuilt from the feeds on each device; holds a short summary, never the article.
@Model
public final class FeedItem {
    public var itemID: String = ""
    public var sourceID: String = ""
    public var title: String = ""
    public var link: String?
    public var summary: String?
    /// The whole post when the feed carries it. Stays on this device and leaves with the item.
    public var fullText: String?
    public var author: String?
    public var publishedAt: Date = Date.now
    public var fetchedAt: Date = Date.now
    /// An episode's length.
    public var durationSeconds: Int?
    /// The item's guid from its feed, to find an episode in Apple Podcasts.
    public var guid: String?
    /// The site's categories for the item, one a line, for filters.
    public var tags: String?
    /// True when the feed gave the item no date, so it was dated when first fetched. The feed may
    /// list it again after it expires, so its record is kept even with reading history off.
    public var undated: Bool = false

    public init(itemID: String, sourceID: String, title: String, link: String?, summary: String?, fullText: String? = nil, author: String?, publishedAt: Date, fetchedAt: Date = .now, durationSeconds: Int? = nil, guid: String? = nil) {
        self.durationSeconds = durationSeconds
        self.guid = guid
        self.itemID = itemID
        self.sourceID = sourceID
        self.title = title
        self.link = link
        self.summary = summary
        self.fullText = fullText
        self.author = author
        self.publishedAt = publishedAt
        self.fetchedAt = fetchedAt
    }

    public var linkURL: URL? { WebLink.url(link) }

    /// What a news filter reads.
    public var filterText: FilterQuery.Text {
        FilterQuery.Text(
            title: title,
            summary: summary,
            author: author,
            link: link,
            tags: (tags ?? "").split(separator: "\n").map(String.init),
            kind: PostKind.classify(summary: summary, fullText: fullText)
        )
    }
}

/// Validators and errors from the last fetch of one source.
@Model
public final class FetchState {
    public var sourceID: String = ""
    public var etag: String?
    public var lastModified: String?
    public var lastFetchedAt: Date?
    public var lastError: String?
    /// Failed fetches in a row, not counting ones made offline. It slows the next try
    /// (`NewsRules.retryInterval`) and, from `NewsRules.failingAfter`, marks the feed in Settings.
    public var failureCount: Int = 0
    /// Set on the first successful fetch: items published before it are never added,
    /// so a new source starts with today's items (or yesterday's) instead of its whole backlog.
    public var backfillCutoff: Date?
    /// When this device began counting the feed's posts (`PostCount`).
    public var countingSince: Date?
    /// The last time the feed answered, so posts that came and went between two visits still count.
    public var lastAnsweredAt: Date?

    public init(sourceID: String) {
        self.sourceID = sourceID
    }

    /// The sources whose feeds have failed `NewsRules.failingAfter` times in a row, shown as
    /// "Couldn't load" in Settings.
    public static func failing(_ states: [FetchState]) -> Set<String> {
        Set(states.filter { $0.failureCount >= NewsRules.failingAfter }.map(\.sourceID))
    }
}
#endif
