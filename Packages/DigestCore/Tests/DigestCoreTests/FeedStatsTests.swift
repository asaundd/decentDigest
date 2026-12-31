import Foundation
import Testing
@testable import DigestCore

@Suite struct FeedStatsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    private func feed(_ id: String, posted: Int, since days: Double = 90) -> FeedStats.Feed {
        .init(sourceID: id, title: id, posted: posted, countingSince: ago(days))
    }

    @Test func engagementIsPostsAWeekTimesTheShareRead() throws {
        let records: [FeedStats.Record] = [
            .init(sourceID: "a", status: .read, firstShownAt: ago(3), openedAt: ago(2)),
            .init(sourceID: "a", status: .saved, firstShownAt: ago(3), savedAt: ago(3)),
            .init(sourceID: "a", status: .read, firstShownAt: ago(3), resolvedAt: ago(2)),
            .init(sourceID: "a", status: .ignored, firstShownAt: ago(10), resolvedAt: ago(1)),
            // Still in the list: no opinion yet.
            .init(sourceID: "a", status: .new, firstShownAt: ago(1)),
            // Before the period.
            .init(sourceID: "a", status: .ignored, firstShownAt: ago(40), resolvedAt: ago(33)),
        ]
        let row = try #require(FeedStats.rows(feeds: [feed("a", posted: 14, since: 7)], records: records, now: now).first)
        #expect(row.readRate == 0.5)
        #expect(abs(row.postsPerWeek - 14) < 0.001)
        #expect(abs((row.engagement ?? 0) - 7) < 0.001)
        #expect((row.opened, row.saved, row.swipedAway, row.leftUntouched) == (1, 1, 1, 1))
    }

    @Test func clearAllCountsNeitherWay() throws {
        let batch = ago(2)
        let records: [FeedStats.Record] = [
            .init(sourceID: "a", status: .read, firstShownAt: ago(3), openedAt: ago(2.5), resolvedAt: batch, clearedAt: batch),
            .init(sourceID: "a", status: .read, firstShownAt: ago(3), resolvedAt: ago(1), clearedAt: ago(1)),
            // From a build that didn't note Clear all: the same time, to the instant, on more than one item.
            .init(sourceID: "a", status: .read, firstShownAt: ago(5), resolvedAt: ago(4)),
            .init(sourceID: "b", status: .read, firstShownAt: ago(5), resolvedAt: ago(4)),
        ]
        let rows = FeedStats.rows(feeds: [feed("a", posted: 4), feed("b", posted: 1)], records: records, now: now)
        #expect(rows.first?.id == "a")
        #expect(rows.first?.decided == 1)
        #expect(rows.first?.readRate == 1)
        #expect(rows.last?.engagement == nil)
    }

    @Test func filteredItemsAreCountedButDontLowerTheRate() throws {
        let records: [FeedStats.Record] = [
            .init(sourceID: "a", status: .read, firstShownAt: ago(3), openedAt: ago(2)),
            .init(sourceID: "a", status: .filtered, filteredAt: ago(2)),
        ]
        let row = try #require(FeedStats.rows(feeds: [feed("a", posted: 2, since: 7)], records: records, now: now).first)
        #expect(row.filtered == 1)
        #expect(row.readRate == 1)
        #expect(abs((row.engagement ?? 0) - 1) < 0.001)
    }

    @Test func numbersReadPlainly() {
        #expect(FeedStats.score(4.83) == "4.8")
        #expect(FeedStats.score(9.96) == "10")
        #expect(FeedStats.score(12.4) == "12")
        #expect(FeedStats.postsPhrase(1.1) == "1 post a week")
        #expect(FeedStats.postsPhrase(0.3) == "under 1 post a week")
        #expect(FeedStats.postsPhrase(0) == "0 posts a week")
    }

    @Test func theExportIsASpreadsheet() {
        let row = HistoryExport.Row(
            site: "Example, Inc.", kind: "News", title: "=SUM(1) \"quoted\"", link: "https://example.com/a", summary: "Two\nlines",
            published: Date(timeIntervalSince1970: 0), filter: nil,
            record: .init(sourceID: "a", status: .read, firstShownAt: Date(timeIntervalSince1970: 60), openedAt: Date(timeIntervalSince1970: 120))
        )
        let lines = HistoryExport.csv([row], timeZone: TimeZone(identifier: "UTC")!).components(separatedBy: "\r\n")
        #expect(lines[0] == "\u{FEFF}Outcome,Site,Kind,Title,Summary,Link,Published,First shown,Opened,Read in full,Saved,Left the list,Filter")
        #expect(lines[1] == "Opened,\"Example, Inc.\",News,\"'=SUM(1) \"\"quoted\"\"\",\"Two\nlines\",https://example.com/a,1970-01-01 00:00:00,1970-01-01 00:01:00,1970-01-01 00:02:00,,,,")
    }
}
