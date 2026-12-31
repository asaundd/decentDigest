#if canImport(SwiftData)
import Foundation
import SwiftData

public extension ItemState {
    var record: FeedStats.Record {
        FeedStats.Record(
            sourceID: sourceID, status: status, firstShownAt: firstShownAt, openedAt: openedAt, readInDepthAt: readInDepthAt,
            savedAt: savedAt, resolvedAt: resolvedAt, clearedAt: clearedAt, filteredAt: filteredAt
        )
    }
}

/// Reads the reading history for Feed statistics and the export, off the main thread.
@ModelActor
public actor HistoryReader {
    /// Settings › Feed statistics: a row for each followed news site.
    public func statistics(now: Date = AppClock.now) throws -> [FeedStats.Row] {
        let newsRaw = SourceKind.news.rawValue
        let sources = try modelContext.fetch(FetchDescriptor<Source>(predicate: #Predicate { $0.kind == newsRaw }))
        let start = FeedStats.start(now: now)
        let counts = Dictionary(grouping: try modelContext.fetch(FetchDescriptor<PostCount>(predicate: #Predicate { $0.day >= start })), by: \.sourceID)
        let fetches = Dictionary(try modelContext.fetch(FetchDescriptor<FetchState>()).map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
        let feeds = sources.map { source in
            FeedStats.Feed(
                sourceID: source.id,
                title: source.title,
                posted: (counts[source.id] ?? []).reduce(0) { $0 + $1.count },
                countingSince: fetches[source.id]?.countingSince ?? now
            )
        }
        return FeedStats.rows(feeds: feeds, records: try modelContext.fetch(FetchDescriptor<ItemState>()).map(\.record), now: now)
    }

    /// Settings › Reading history › Export: writes the whole history to a CSV file and returns where it is.
    /// The file is in the app's temporary folder, which iOS empties on its own.
    public func export(now: Date = AppClock.now) throws -> URL {
        let sources = Dictionary(try modelContext.fetch(FetchDescriptor<Source>()).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let items = Dictionary(try modelContext.fetch(FetchDescriptor<FeedItem>()).map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        let saved = Dictionary(try modelContext.fetch(FetchDescriptor<SavedItem>()).map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = try modelContext.fetch(FetchDescriptor<ItemState>()).map { state in
            // Records from earlier builds don't say what the item was; it may still be here or in Saved.
            let item = items[state.itemID]
            let kept = saved[state.itemID]
            let source = sources[state.sourceID]
            let kind = source?.kind ?? kept?.kind
            return HistoryExport.Row(
                site: source?.title ?? state.sourceTitle ?? kept?.sourceTitle ?? "No longer followed",
                kind: kind == nil ? "" : kind == SourceKind.podcast.rawValue ? "Podcast" : "News",
                title: state.title ?? item?.title ?? kept?.title,
                link: state.link ?? item?.link ?? kept?.link,
                summary: state.summary ?? item?.summary ?? kept?.summary,
                published: state.publishedAt ?? item?.publishedAt ?? kept?.publishedAt,
                filter: state.filterQuery,
                record: state.record
            )
        }
        let day = now.formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appending(path: "Decent digest reading history \(day).csv")
        try Data(HistoryExport.csv(rows).utf8).write(to: url, options: .atomic)
        return url
    }
}
#endif
