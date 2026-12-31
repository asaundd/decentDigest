import DigestCore
import SwiftData
import SwiftUI

/// Settings › Feed statistics: each followed news site, highest engagement first, with how much it posts
/// and how much of that the reader reads. A tap on a site shows its other numbers.
struct FeedStatisticsPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query private var sources: [Source]

    /// Nil until the numbers are worked out. Kept as they were when the page opened, so a site just
    /// unfollowed stays where it is, with Follow to undo.
    @State private var rows: [FeedStats.Row]?
    @State private var openIDs: Set<String> = []
    /// Sites to unfollow when the reader leaves the page.
    @State private var leaving: Set<String> = []
    /// Sites already unfollowed because the app went to the background, with what it takes to follow
    /// them again.
    @State private var left: [String: Following.Feed] = [:]

    var body: some View {
        SettingsPage(title: "Feed statistics", subtitle: "How much each site posts and how much of it you read, over the last \(FeedStats.days) days.") {
            if let rows {
                if rows.isEmpty {
                    Text("Sites you follow in News will show here.")
                        .foregroundStyle(Theme.secondary)
                } else {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            SettingsDivider()
                        }
                        self.row(row)
                    }
                    PlainRule(spacing: 20)
                    explanation
                }
            } else {
                PlaceholderBars()
            }
        }
        .task {
            guard rows == nil else { return }
            let container = context.container
            // Off the main thread: a year of history can be thousands of records.
            rows = await Task.detached { try? await HistoryReader(modelContainer: container).statistics() }.value ?? []
        }
        .onDisappear { unfollowLeaving() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { unfollowLeaving() }
        }
    }

    private func row(_ row: FeedStats.Row) -> some View {
        let isOpen = openIDs.contains(row.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button {
                    if isOpen { openIDs.remove(row.id) } else { openIDs.insert(row.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.ink)
                        Text(summary(row))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StillButtonStyle())
                .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
                FollowLink(title: row.title, isFollowing: isFollowing(row.id)) { toggleFollowing(row.id) }
            }
            if isOpen {
                details(row)
                    .padding(.top, 8)
            }
        }
        .padding(.vertical, 10)
    }

    private func summary(_ row: FeedStats.Row) -> String {
        guard let engagement = row.engagement, let rate = row.readRate else {
            return "No score yet · \(FeedStats.postsPhrase(row.postsPerWeek))"
        }
        return "Engagement \(FeedStats.score(engagement)) · \(FeedStats.postsPhrase(row.postsPerWeek)) · \(FeedStats.percent(rate)) read"
    }

    private func details(_ row: FeedStats.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            number("Posted", row.posted)
            number("Opened", row.opened)
            number("Read in full", row.readInDepth)
            number("Saved", row.saved)
            number("Marked read without opening", row.swipedAway)
            number("Left untouched", row.leftUntouched)
            number("Filtered out", row.filtered)
            line("Last opened", row.lastOpened.map { $0.formatted(.dateTime.month().day()) } ?? "Not in this period")
        }
    }

    private func number(_ label: String, _ value: Int) -> some View {
        line(label, value.formatted())
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 12)
            Text(value)
                .monospacedDigit()
                .foregroundStyle(Theme.itemInk)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Engagement is posts a week times the share you read: about how many of a site’s items you read each week. Opening or saving an item counts as reading it.")
            Text("Items you cleared with Clear all, and items a news filter hid, don’t count for or against a site. Posts are counted on this device as they arrive.")
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Following

    private func isFollowing(_ id: String) -> Bool {
        !leaving.contains(id) && left[id] == nil
    }

    /// Unfollow waits until the reader leaves the page, so Follow puts everything back as it was.
    private func toggleFollowing(_ id: String) {
        if let feed = left.removeValue(forKey: id) {
            Following.follow(feed, id: id, in: context)
        } else if leaving.contains(id) {
            leaving.remove(id)
        } else {
            leaving.insert(id)
        }
    }

    private func unfollowLeaving() {
        for source in sources where leaving.contains(source.id) {
            left[source.id] = Following.Feed(
                kind: .news, feedURL: source.feedURL, title: source.title,
                siteURL: source.siteURL, category: source.category, appleID: source.appleID
            )
            Following.unfollow(source.feedURL, kind: .news, in: context)
        }
        leaving = []
    }
}
