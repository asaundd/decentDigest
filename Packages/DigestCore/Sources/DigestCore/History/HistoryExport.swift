import Foundation

/// The reading history as a spreadsheet file (CSV), one row per item, for Settings › Reading history.
public enum HistoryExport {
    public struct Row: Sendable {
        public var site: String
        /// "News" or "Podcast".
        public var kind: String
        public var title: String?
        public var link: String?
        public var summary: String?
        public var published: Date?
        /// The words of the filter that hid it.
        public var filter: String?
        public var record: FeedStats.Record

        public init(site: String, kind: String, title: String?, link: String?, summary: String?, published: Date?, filter: String?, record: FeedStats.Record) {
            self.site = site
            self.kind = kind
            self.title = title
            self.link = link
            self.summary = summary
            self.published = published
            self.filter = filter
            self.record = record
        }
    }

    static let header = [
        "Outcome", "Site", "Kind", "Title", "Summary", "Link", "Published",
        "First shown", "Opened", "Read in full", "Saved", "Left the list", "Filter",
    ]

    /// Newest first. Dates are in the device's time zone, in a form spreadsheets read as dates.
    public static func csv(_ rows: [Row], timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func date(_ date: Date?) -> String { date.map(format.string) ?? "" }

        let batches = FeedStats.clearedBatches(rows.map(\.record))
        func when(_ row: Row) -> Date {
            row.record.firstShownAt ?? row.record.filteredAt ?? row.published ?? row.record.resolvedAt ?? .distantPast
        }
        let lines = rows.sorted { when($0) > when($1) }.map { row in
            [
                outcome(row.record, batches: batches), row.site, row.kind, row.title ?? "", row.summary ?? "", row.link ?? "",
                date(row.published), date(row.record.firstShownAt), date(row.record.openedAt), date(row.record.readInDepthAt),
                date(row.record.savedAt), date(row.record.resolvedAt), row.filter ?? "",
            ]
        }
        // The mark at the start tells Excel the file is UTF-8, so accents and curly quotes survive.
        return "\u{FEFF}" + ([header] + lines).map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// The furthest the reader went with an item, in a few words.
    static func outcome(_ record: FeedStats.Record, batches: Set<Date>) -> String {
        if record.wasSaved { return "Saved" }
        if record.readInDepthAt != nil { return "Read in full" }
        if record.openedAt != nil { return "Opened" }
        switch record.status {
        case .filtered: return "Filtered out"
        case .ignored: return "Left untouched"
        case .useful: return "Marked relevant"
        case .notRelevant: return "Marked not relevant"
        case .new, .unread, .read, .saved: break
        }
        if FeedStats.wasCleared(record, batches: batches) { return "Cleared with Clear all" }
        return record.resolvedAt == nil ? "Still in the list" : "Marked read without opening"
    }

    /// One value, quoted when it needs to be. Titles come from the web, so one that starts like a formula
    /// gets an apostrophe in front, which spreadsheets take as "this is text".
    static func field(_ value: String) -> String {
        var text = value
        if let first = text.first, "=+-@\t\r".contains(first) { text = "'" + text }
        guard text.contains(where: { "\",".contains($0) || $0.isNewline }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
