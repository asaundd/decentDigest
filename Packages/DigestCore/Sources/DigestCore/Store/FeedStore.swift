#if canImport(SwiftData)
import Foundation
import SwiftData

/// The one place that writes fetched feeds into SwiftData, off the main thread.
@ModelActor
public actor FeedStore {
    /// Merges records doubled by iCloud sync, fetches every followed feed and show that is due,
    /// stores new items and prunes expired ones.
    /// - Parameters:
    ///   - force: fetch every source now, even if it was fetched recently.
    ///   - only: fetch only news feeds or only shows; nil fetches both.
    ///   - keepsHistory: false when reading history is off, so expired items leave no record.
    /// - Returns: how many feeds were checked, and whether none could be reached for want of a connection.
    @discardableResult
    public func refresh(force: Bool = false, only kind: SourceKind? = nil, keepsHistory: Bool = true, now: Date = .now, fetcher: FeedFetcher = FeedFetcher()) async -> Outcome {
        // Records that iCloud brought in twice are folded together first, so a feed followed
        // on two devices is fetched once.
        _ = try? SyncDuplicates.merge(in: modelContext)
        // Filters may have changed on another device.
        NewsFilters.apply(in: modelContext, now: now)
        startCounting(now: now)
        try? modelContext.save()
        let jobs: [Job]
        do {
            jobs = try dueJobs(force: force, kind: kind, now: now)
        } catch {
            return Outcome(checked: 0, offline: false)
        }
        guard !jobs.isEmpty else { return Outcome(checked: 0, offline: false) }
        var reached = 0
        var offline = 0

        await withTaskGroup(of: (Job, Swift.Result<FeedFetcher.Result, Error>).self) { group in
            var queue = jobs.makeIterator()
            for _ in 0..<NewsRules.maxConcurrentFetches {
                guard let job = queue.next() else { break }
                group.addTask { await Self.run(job, with: fetcher) }
            }
            for await (job, result) in group {
                switch result {
                case .success: reached += 1
                case .failure(let error): if Connectivity.isOffline(error) { offline += 1 }
                }
                store(result, for: job, now: now)
                // Before the save, so an item a filter hides never shows for a moment.
                if job.kind == .news { NewsFilters.apply(to: job.sourceID, in: modelContext, now: now) }
                // Save per feed so headlines appear as each feed arrives.
                try? modelContext.save()
                if let next = queue.next() {
                    group.addTask { await Self.run(next, with: fetcher) }
                }
            }
        }

        try? prune(now: now, keepsHistory: keepsHistory)
        try? modelContext.save()
        return Outcome(checked: jobs.count, offline: reached == 0 && offline > 0)
    }

    public struct Outcome: Sendable {
        /// Feeds checked, whether or not they answered.
        public var checked: Int
        /// True when no feed answered because the device has no connection.
        public var offline: Bool
    }

    /// Deletes cached items past the expiry window. Items shown but never touched are recorded as ignored,
    /// unless reading history is off: then the record of an expired item goes too (saved items keep theirs).
    /// A dated item that has expired is never stored again, so nothing comes back. An item the feed sent
    /// without a date would come back as new while the feed still lists it, so its record always stays.
    /// Then the history drops records untouched for 12 months.
    public func prune(now: Date = .now, keepsHistory: Bool = true) throws {
        let cutoff = NewsRules.expiryCutoff(now: now)
        let expired = try modelContext.fetch(FetchDescriptor<FeedItem>(predicate: #Predicate { $0.publishedAt < cutoff }))
        if !expired.isEmpty {
            let expiredIDs = Set(expired.map(\.itemID))
            let undatedIDs = Set(expired.filter(\.undated).map(\.itemID))
            let items = Dictionary(expired.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
            let saved = keepsHistory ? [] : Set(try modelContext.fetch(FetchDescriptor<SavedItem>()).map(\.itemID))
            for state in try modelContext.fetch(FetchDescriptor<ItemState>()) where expiredIDs.contains(state.itemID) {
                // The last chance to note what the item was, for records from earlier builds.
                if let item = items[state.itemID] { state.describe(item) }
                if !keepsHistory, !undatedIDs.contains(state.itemID), !saved.contains(state.itemID) {
                    modelContext.delete(state)
                } else if state.resolvedAt == nil, state.status.isUnread {
                    state.status = .ignored
                    state.resolvedAt = now
                }
            }
            for item in expired { modelContext.delete(item) }
        }
        let counted = FeedStats.start(now: now)
        for count in try modelContext.fetch(FetchDescriptor<PostCount>(predicate: #Predicate { $0.day < counted })) {
            modelContext.delete(count)
        }
        try pruneHistory(now: now)
        try modelContext.save()
    }

    /// Deletes reading records with nothing newer than 12 months, so the history stays a steady size.
    /// Saved items keep theirs.
    func pruneHistory(now: Date = .now) throws {
        let cutoff = NewsRules.historyCutoff(now: now)
        // Only records first shown before the cutoff can qualify.
        let old = try modelContext.fetch(FetchDescriptor<ItemState>(predicate: #Predicate { state in
            state.firstShownAt.flatMap { $0 < cutoff } ?? true
        }))
        guard !old.isEmpty else { return }
        let saved = Set(try modelContext.fetch(FetchDescriptor<SavedItem>()).map(\.itemID))
        for state in old where !saved.contains(state.itemID) && state.status != .saved {
            let last = [state.firstShownAt, state.openedAt, state.readInDepthAt, state.savedAt, state.resolvedAt, state.filteredAt].compactMap { $0 }.max() ?? .distantPast
            if last < cutoff { modelContext.delete(state) }
        }
    }

    /// Stores a feed's text as if it had just been fetched.
    func storeForTesting(_ feed: String, sourceID: String, feedURL: String, now: Date) {
        guard let parsed = try? FeedParser.parse(Data(feed.utf8)) else { return }
        startCounting(now: now)
        let job = Job(sourceID: sourceID, kind: .news, feedURL: feedURL)
        store(.success(.fetched(parsed, etag: nil, lastModified: nil)), for: job, now: now)
        NewsFilters.apply(to: sourceID, in: modelContext, now: now)
        try? modelContext.save()
    }

    // MARK: Private

    private struct Job: Sendable {
        var sourceID: String
        var kind: SourceKind
        var feedURL: String
        var etag: String?
        var lastModified: String?
    }

    private static func run(_ job: Job, with fetcher: FeedFetcher) async -> (Job, Swift.Result<FeedFetcher.Result, Error>) {
        do {
            return (job, .success(try await fetcher.fetch(feedURL: job.feedURL, etag: job.etag, lastModified: job.lastModified)))
        } catch {
            return (job, .failure(error))
        }
    }

    private func dueJobs(force: Bool, kind: SourceKind?, now: Date) throws -> [Job] {
        let sources = try modelContext.fetch(FetchDescriptor<Source>(sortBy: [SortDescriptor(\.sortOrder)]))
        let states = Dictionary(try modelContext.fetch(FetchDescriptor<FetchState>()).map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
        return sources.compactMap { source in
            let sourceKind = SourceKind(rawValue: source.kind) ?? .news
            if let kind, sourceKind != kind { return nil }
            let state = states[source.id]
            if !force, let last = state?.lastFetchedAt,
               now.timeIntervalSince(last) < NewsRules.retryInterval(failures: state?.failureCount ?? 0) {
                return nil
            }
            // Until a source has a backfill cutoff, fetch it in full so the cutoff can be set.
            let hasCutoff = state?.backfillCutoff != nil
            return Job(
                sourceID: source.id,
                kind: sourceKind,
                feedURL: source.feedURL,
                etag: hasCutoff ? state?.etag : nil,
                lastModified: hasCutoff ? state?.lastModified : nil
            )
        }
    }

    private func fetchState(for sourceID: String) -> FetchState {
        let descriptor = FetchDescriptor<FetchState>(predicate: #Predicate { $0.sourceID == sourceID })
        if let state = try? modelContext.fetch(descriptor).first { return state }
        let state = FetchState(sourceID: sourceID)
        modelContext.insert(state)
        return state
    }

    private func store(_ result: Swift.Result<FeedFetcher.Result, Error>, for job: Job, now: Date) {
        let state = fetchState(for: job.sourceID)
        state.lastFetchedAt = now
        switch result {
        case .failure(let error):
            state.lastError = String(describing: error)
            // A missing connection says nothing about the feed, so only real failures count.
            if !Connectivity.isOffline(error) { state.failureCount += 1 }
        case .success(.notModified):
            state.lastAnsweredAt = now
            state.lastError = nil
            state.failureCount = 0
        case .success(.fetched(let feed, let etag, let lastModified)):
            state.etag = etag
            state.lastModified = lastModified
            state.lastError = nil
            state.failureCount = 0
            let lastAnswered = state.lastAnsweredAt
            state.lastAnsweredAt = now
            if state.countingSince == nil { state.countingSince = now }
            let backfillCutoff: Date
            if let existing = state.backfillCutoff {
                backfillCutoff = existing
            } else {
                let dates = feed.items.map { $0.published ?? now }
                // News starts with today's items; a new show with its newest episode from the last week.
                backfillCutoff = job.kind == .podcast
                    ? PodcastRules.backfillCutoff(publishedDates: dates, now: now)
                    : NewsRules.backfillCutoff(publishedDates: dates, now: now)
                state.backfillCutoff = backfillCutoff
                removeUntouchedItems(sourceID: job.sourceID, before: backfillCutoff)
            }
            let added = insert(feed.items, sourceID: job.sourceID, feedURL: job.feedURL, notBefore: backfillCutoff, now: now)
            var dates = added
            if let lastAnswered {
                // Posts from since the last visit that are already too old to show: a week or more away.
                let expiry = NewsRules.expiryCutoff(now: now)
                dates += feed.items.compactMap(\.published).filter { $0 < expiry && $0 > lastAnswered && $0 >= backfillCutoff }
            }
            if job.kind == .news {
                count(dates, sourceID: job.sourceID)
                // A new site's first items can be from before it was followed.
                if let oldest = dates.min(), let since = state.countingSince, oldest < since { state.countingSince = oldest }
            }
        }
    }

    /// Clears cached items from before a new backfill cutoff that the reader never saw.
    private func removeUntouchedItems(sourceID: String, before cutoff: Date) {
        let descriptor = FetchDescriptor<FeedItem>(predicate: #Predicate { $0.sourceID == sourceID && $0.publishedAt < cutoff })
        guard let old = try? modelContext.fetch(descriptor), !old.isEmpty else { return }
        let stateDescriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.sourceID == sourceID })
        let touched = Set(((try? modelContext.fetch(stateDescriptor)) ?? []).filter { $0.openedAt != nil || $0.resolvedAt != nil }.map(\.itemID))
        for item in old where !touched.contains(item.itemID) {
            modelContext.delete(item)
        }
    }

    /// Starts the post count for feeds followed before this device kept one, from the items it still has:
    /// everything they posted in the last week.
    private func startCounting(now: Date) {
        let uncounted = ((try? modelContext.fetch(FetchDescriptor<FetchState>())) ?? []).filter { $0.countingSince == nil && $0.backfillCutoff != nil }
        guard !uncounted.isEmpty else { return }
        let news = Set(((try? modelContext.fetch(FetchDescriptor<Source>())) ?? []).filter { $0.kind == SourceKind.news.rawValue }.map(\.id))
        for state in uncounted where news.contains(state.sourceID) {
            let sourceID = state.sourceID
            let items = (try? modelContext.fetch(FetchDescriptor<FeedItem>(predicate: #Predicate { $0.sourceID == sourceID }))) ?? []
            count(items.map(\.publishedAt), sourceID: sourceID)
            state.countingSince = max(NewsRules.expiryCutoff(now: now), state.backfillCutoff ?? now)
        }
    }

    private func count(_ dates: [Date], sourceID: String) {
        guard !dates.isEmpty else { return }
        let existing = (try? modelContext.fetch(FetchDescriptor<PostCount>(predicate: #Predicate { $0.sourceID == sourceID }))) ?? []
        var byDay = Dictionary(existing.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        for (day, posts) in Dictionary(grouping: dates, by: { Calendar.current.startOfDay(for: $0) }) {
            if let known = byDay[day] {
                known.count += posts.count
            } else {
                let new = PostCount(sourceID: sourceID, day: day, count: posts.count)
                modelContext.insert(new)
                byDay[day] = new
            }
        }
    }

    /// Stores the items not stored yet, and returns the dates they came out.
    private func insert(_ items: [ParsedItem], sourceID: String, feedURL: String, notBefore backfillCutoff: Date, now: Date) -> [Date] {
        var added: [Date] = []
        let cutoff = max(NewsRules.expiryCutoff(now: now), backfillCutoff)
        let descriptor = FetchDescriptor<FeedItem>(predicate: #Predicate { $0.sourceID == sourceID })
        var known = Dictionary(((try? modelContext.fetch(descriptor)) ?? []).map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        for item in items {
            let itemID = ItemID.make(feedURL: feedURL, guidOrLink: item.identity)
            if let existing = known[itemID] {
                // A later fetch can carry more than the first: a corrected title, the full text, the author,
                // the length or the guid.
                if existing.title != item.title, !item.title.isEmpty { existing.title = item.title }
                if existing.fullText == nil, let fullText = item.fullText { existing.fullText = fullText }
                if existing.author == nil, let author = item.author { existing.author = author }
                if existing.durationSeconds == nil, let duration = item.durationSeconds { existing.durationSeconds = duration }
                if existing.tags == nil, !item.tags.isEmpty { existing.tags = item.tags.joined(separator: "\n") }
                if existing.guid == nil, let guid = item.guid { existing.guid = guid }
                continue
            }
            let published = item.published ?? now
            guard published >= cutoff else { continue }
            let feedItem = FeedItem(
                itemID: itemID,
                sourceID: sourceID,
                title: item.title,
                link: item.link,
                summary: item.summary,
                fullText: item.fullText,
                author: item.author,
                // A future date (bad clock on the server) would pin an item to the top.
                publishedAt: min(published, now),
                fetchedAt: now,
                durationSeconds: item.durationSeconds,
                guid: item.guid
            )
            feedItem.undated = item.published == nil
            feedItem.tags = item.tags.isEmpty ? nil : item.tags.joined(separator: "\n")
            modelContext.insert(feedItem)
            known[itemID] = feedItem
            added.append(feedItem.publishedAt)
        }
        return added
    }
}
#endif
