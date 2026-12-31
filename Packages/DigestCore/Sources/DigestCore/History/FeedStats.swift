import Foundation

/// How much each followed site posts and how much of it the reader reads, for Settings › Feed statistics.
/// Worked out on the device from the reading history each time the page opens; nothing here is stored.
public enum FeedStats {
    public static let days = 30

    /// What the reading history says about one item.
    public struct Record: Sendable {
        public var sourceID: String
        public var status: ItemStatus
        public var firstShownAt: Date?
        public var openedAt: Date?
        public var readInDepthAt: Date?
        public var savedAt: Date?
        public var resolvedAt: Date?
        public var clearedAt: Date?
        public var filteredAt: Date?

        public init(sourceID: String, status: ItemStatus, firstShownAt: Date? = nil, openedAt: Date? = nil, readInDepthAt: Date? = nil, savedAt: Date? = nil, resolvedAt: Date? = nil, clearedAt: Date? = nil, filteredAt: Date? = nil) {
            self.sourceID = sourceID
            self.status = status
            self.firstShownAt = firstShownAt
            self.openedAt = openedAt
            self.readInDepthAt = readInDepthAt
            self.savedAt = savedAt
            self.resolvedAt = resolvedAt
            self.clearedAt = clearedAt
            self.filteredAt = filteredAt
        }

        var wasSaved: Bool { savedAt != nil || status == .saved }
        /// Opened, even just the card, or saved. Relevant, from earlier builds, counts too.
        var wasRead: Bool { openedAt != nil || readInDepthAt != nil || wasSaved || status == .useful }
    }

    /// One followed site, with how many items it posted since counting began.
    public struct Feed: Sendable {
        public var sourceID: String
        public var title: String
        public var posted: Int
        /// When this device began counting the site's posts.
        public var countingSince: Date

        public init(sourceID: String, title: String, posted: Int, countingSince: Date) {
            self.sourceID = sourceID
            self.title = title
            self.posted = posted
            self.countingSince = countingSince
        }
    }

    public struct Row: Sendable, Identifiable, Equatable {
        public var id: String
        public var title: String
        public var posted = 0
        public var postsPerWeek = 0.0
        public var opened = 0
        public var readInDepth = 0
        public var saved = 0
        /// Opened or saved.
        public var read = 0
        /// Marked read without opening.
        public var swipedAway = 0
        /// Shown, never touched, and expired.
        public var leftUntouched = 0
        public var filtered = 0
        public var lastOpened: Date?

        /// Items the reader decided on, one way or the other. Items cleared with Clear all, hidden by a
        /// filter, or still waiting in the list say nothing about interest, so they aren't here.
        public var decided: Int { read + swipedAway + leftUntouched }
        /// The share of those the reader read; nil until there's something to go on.
        public var readRate: Double? { decided == 0 ? nil : Double(read) / Double(decided) }
        /// Posts a week that reach the digest times the share read: about how many of the site's items
        /// the reader reads in a week. Posts a filter hides aren't counted for or against the site.
        public var engagement: Double? {
            readRate.map { rate in
                let hidden = posted == 0 ? 0 : min(1, Double(filtered) / Double(posted))
                return postsPerWeek * (1 - hidden) * rate
            }
        }
    }

    /// The start of the period, at the beginning of a day.
    public static func start(now: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: -days, to: now) ?? now.addingTimeInterval(-Double(days) * 86_400)
        return calendar.startOfDay(for: day)
    }

    /// A row for each site, highest engagement first. Sites with nothing to go on yet come last.
    public static func rows(feeds: [Feed], records: [Record], now: Date, calendar: Calendar = .current) -> [Row] {
        let start = start(now: now, calendar: calendar)
        let batches = clearedBatches(records)
        let bySource = Dictionary(grouping: records.filter { record in
            (record.firstShownAt ?? record.filteredAt ?? record.resolvedAt).map { $0 >= start } ?? false
        }, by: \.sourceID)

        return feeds.map { feed in
            var row = Row(id: feed.sourceID, title: feed.title)
            row.posted = feed.posted
            // At least a day, so a site just followed doesn't divide by almost nothing.
            let covered = max(86_400, now.timeIntervalSince(max(start, feed.countingSince)))
            row.postsPerWeek = Double(feed.posted) / covered * 7 * 86_400
            for record in bySource[feed.sourceID] ?? [] {
                if record.wasRead {
                    row.read += 1
                    if record.openedAt != nil || record.readInDepthAt != nil { row.opened += 1 }
                    if record.readInDepthAt != nil { row.readInDepth += 1 }
                    if record.wasSaved { row.saved += 1 }
                    row.lastOpened = [row.lastOpened, record.openedAt].compactMap { $0 }.max()
                } else if record.status == .filtered {
                    row.filtered += 1
                } else if wasCleared(record, batches: batches) {
                    continue
                } else if record.status == .ignored {
                    row.leftUntouched += 1
                } else if record.resolvedAt != nil {
                    row.swipedAway += 1
                }
            }
            return row
        }
        .sorted { a, b in
            switch (a.engagement, b.engagement) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: break
            }
            if a.readRate != b.readRate { return (a.readRate ?? 0) > (b.readRate ?? 0) }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    /// Whether Clear all took the item off the list. Builds before `clearedAt` didn't say, but Clear all
    /// gave every item in one go the very same time, which two swipes never share.
    public static func wasCleared(_ record: Record, batches: Set<Date>) -> Bool {
        if record.clearedAt != nil { return true }
        guard record.status == .read, let resolved = record.resolvedAt else { return false }
        return batches.contains(resolved)
    }

    /// The times at which more than one item was marked read at once.
    public static func clearedBatches(_ records: [Record]) -> Set<Date> {
        var counts: [Date: Int] = [:]
        for record in records where record.status == .read {
            if let resolved = record.resolvedAt { counts[resolved, default: 0] += 1 }
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    // MARK: Words

    /// "4.8", or "12" from 10 up.
    public static func score(_ value: Double) -> String {
        let tenths = (value * 10).rounded() / 10
        return tenths >= 10 ? String(Int(value.rounded())) : String(format: "%.1f", tenths)
    }

    /// "12 posts a week", "1 post a week", "Under 1 post a week".
    public static func postsPhrase(_ perWeek: Double) -> String {
        if perWeek > 0, perWeek < 0.75 { return "under 1 post a week" }
        let count = Int(perWeek.rounded())
        return "\(count) \(count == 1 ? "post" : "posts") a week"
    }

    public static func percent(_ rate: Double) -> String {
        "\(Int((rate * 100).rounded()))%"
    }
}
