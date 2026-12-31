#if canImport(SwiftData)
import Foundation
import SwiftData
import Testing
@testable import DigestCore

@MainActor @Suite struct NewsFiltersTests {
    let container: ModelContainer
    let context: ModelContext
    let source = Source(feedURL: "https://www.example.com/feed/", title: "Example")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        container = try DigestStore.makeContainer(inMemory: true)
        context = ModelContext(container)
        context.insert(source)
        for (id, title) in [("video", "Watch the video"), ("news", "A quiet day"), ("opened", "Another video")] {
            context.insert(FeedItem(itemID: id, sourceID: source.id, title: title, link: nil, summary: nil, author: nil, publishedAt: now.addingTimeInterval(-3_600)))
        }
        let opened = ItemState(itemID: "opened", sourceID: source.id, status: .read, firstShownAt: now)
        opened.openedAt = now
        context.insert(opened)
        try context.save()
    }

    private func state(_ id: String) -> ItemState? { ReadingState.state(for: id, in: context) }

    @Test func aFilterHidesWhatMatchesAndLetsGoWhenRemoved() throws {
        let filter = NewsFilter(query: "video", feedKey: "example.com/feed")
        context.insert(filter)
        NewsFilters.apply(in: context, now: now)
        #expect(state("video")?.status == .filtered)
        #expect(state("video")?.filterQuery == "video")
        #expect(state("video")?.title == "Watch the video")
        #expect(state("news") == nil)
        // What the reader opened stays as they left it.
        #expect(state("opened")?.status == .read)

        context.delete(filter)
        NewsFilters.apply(in: context, now: now)
        #expect(state("video") == nil)
    }

    @Test func anotherSitesFilterDoesNothing() {
        context.insert(NewsFilter(query: "video", feedKey: "other.com/feed"))
        NewsFilters.apply(in: context, now: now)
        #expect(state("video") == nil)
    }

    @Test func anItemAlreadyShownComesBackAsNew() throws {
        let item = try #require(try context.fetch(FetchDescriptor<FeedItem>()).first { $0.itemID == "video" })
        ReadingState.markShown(item, in: context, now: now)
        let filter = NewsFilter(query: "video")
        context.insert(filter)
        NewsFilters.apply(in: context, now: now)
        #expect(state("video")?.status == .filtered)
        context.delete(filter)
        NewsFilters.apply(in: context, now: now)
        #expect(state("video")?.status == .new)
        #expect(state("video")?.filteredAt == nil)
    }

    @Test func clearAllAndSaveNoteWhatHappened() throws {
        let items = try context.fetch(FetchDescriptor<FeedItem>())
        ReadingState.clearAll(items.filter { $0.itemID == "news" }, in: context, now: now)
        #expect(state("news")?.clearedAt == now)
        #expect(state("news")?.title == "A quiet day")
        ReadingState.save(try #require(items.first { $0.itemID == "video" }), sourceTitle: "Example", in: context, now: now)
        ReadingState.resolve(itemID: "video", sourceID: source.id, as: .read, in: context, now: now)
        #expect(state("video")?.savedAt == now)
    }

    @Test func theHistoryKeepsItsStatisticsAndNamesAcrossUnfollowing() async throws {
        context.insert(PostCount(sourceID: source.id, day: Calendar.current.startOfDay(for: now), count: 3))
        let fetch = FetchState(sourceID: source.id)
        fetch.countingSince = now.addingTimeInterval(-7 * 86_400)
        context.insert(fetch)
        try context.save()
        let row = try #require(try await HistoryReader(modelContainer: container).statistics(now: now).first)
        #expect(row.posted == 3)
        #expect(row.readRate == 1)

        let id = source.id
        Following.unfollow(source.feedURL, kind: .news, in: context)
        #expect(try context.fetchCount(FetchDescriptor<PostCount>()) == 0)
        #expect(state("opened")?.sourceTitle == "Example")
        Following.follow(.init(kind: .news, feedURL: "https://www.example.com/feed/", title: "Example"), id: id, in: context)
        #expect(try await HistoryReader(modelContainer: container).statistics(now: now).first?.opened == 1)
    }

    @Test func postsAreCountedOnceEach() async throws {
        // Followed before this device counted: the week still here is the start of the count.
        let fetch = FetchState(sourceID: source.id)
        fetch.backfillCutoff = now.addingTimeInterval(-30 * 86_400)
        context.insert(fetch)
        try context.save()
        let store = FeedStore(modelContainer: container)
        let feed = """
        <rss version="2.0"><channel><title>Example</title>
        <item><guid>one</guid><title>One</title><pubDate>\(rssDate(now.addingTimeInterval(-60)))</pubDate></item>
        </channel></rss>
        """
        await store.storeForTesting(feed, sourceID: source.id, feedURL: source.feedURL, now: now)
        await store.storeForTesting(feed, sourceID: source.id, feedURL: source.feedURL, now: now.addingTimeInterval(60))
        #expect(try posts() == 4)

        // Two weeks away: a post that came and went still counts, once.
        let later = now.addingTimeInterval(14 * 86_400)
        let missed = feed.replacingOccurrences(of: "</channel>", with: "<item><guid>two</guid><title>Two</title><pubDate>\(rssDate(now.addingTimeInterval(3 * 86_400)))</pubDate></item></channel>")
        await store.storeForTesting(missed, sourceID: source.id, feedURL: source.feedURL, now: later)
        await store.storeForTesting(missed, sourceID: source.id, feedURL: source.feedURL, now: later.addingTimeInterval(60))
        #expect(try posts() == 5)
    }

    private func posts() throws -> Int {
        try ModelContext(container).fetch(FetchDescriptor<PostCount>()).reduce(0) { $0 + $1.count }
    }

    private func rssDate(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return format.string(from: date)
    }
}
#endif
