#if canImport(SwiftData)
import Foundation
import SwiftData

/// Records what the reader does with a headline. Runs on the view's context so the list updates at once.
public enum ReadingState {
    /// Notes the first time an item is shown, so an item that expires untouched can be marked ignored.
    public static func markShown(_ item: FeedItem, in context: ModelContext, now: Date = AppClock.now) {
        if let state = state(for: item.itemID, in: context) {
            // A record from an earlier build, or an item a filter hid and then let go.
            var changed = state.describe(item)
            if state.firstShownAt == nil { state.firstShownAt = now; changed = true }
            if changed { try? context.save() }
            return
        }
        let state = ItemState(itemID: item.itemID, sourceID: item.sourceID, status: .new, firstShownAt: now)
        state.describe(item)
        context.insert(state)
        try? context.save()
    }

    /// The reader opened the item: its card, or, `inDepth`, the panel, the site or Podcasts.
    public static func markOpened(itemID: String, sourceID: String, inDepth: Bool = false, in context: ModelContext, now: Date = AppClock.now) {
        let state = stateOrNew(itemID: itemID, sourceID: sourceID, in: context, now: now)
        if state.status.isUnread { state.status = .read }
        state.openedAt = now
        if inDepth, state.readInDepthAt == nil { state.readInDepthAt = now }
        try? context.save()
    }

    /// ✓ Read: the item leaves its list, or Saved if it was saved.
    public static func resolve(itemID: String, sourceID: String, as status: ItemStatus, in context: ModelContext, now: Date = AppClock.now) {
        let state = stateOrNew(itemID: itemID, sourceID: sourceID, in: context, now: now)
        state.status = status
        state.resolvedAt = now
        let saved = FetchDescriptor<SavedItem>(predicate: #Predicate { $0.itemID == itemID })
        for item in (try? context.fetch(saved)) ?? [] {
            context.delete(item)
        }
        try? context.save()
    }

    /// Clear all: marks many items read with one fetch and one save, so hundreds take a moment rather
    /// than seconds.
    public static func clearAll(_ items: [FeedItem], in context: ModelContext, now: Date = AppClock.now) {
        guard !items.isEmpty else { return }
        let ids = Array(Set(items.map(\.itemID)))
        let existing = (try? context.fetch(FetchDescriptor<ItemState>(predicate: #Predicate { ids.contains($0.itemID) }))) ?? []
        var byID: [String: ItemState] = [:]
        for state in existing where byID[state.itemID] == nil {
            byID[state.itemID] = state
        }
        for item in items {
            let state: ItemState
            if let found = byID[item.itemID] {
                state = found
            } else {
                state = ItemState(itemID: item.itemID, sourceID: item.sourceID, status: .new, firstShownAt: now)
                context.insert(state)
                byID[item.itemID] = state
            }
            state.describe(item)
            state.status = .read
            state.resolvedAt = now
            state.clearedAt = now
        }
        for saved in (try? context.fetch(FetchDescriptor<SavedItem>(predicate: #Predicate { ids.contains($0.itemID) }))) ?? [] {
            context.delete(saved)
        }
        try? context.save()
    }

    /// Moves a headline or episode to Saved, where it stays until the reader marks it.
    public static func save(_ item: FeedItem, sourceTitle: String, kind: SourceKind = .news, in context: ModelContext, now: Date = AppClock.now) {
        let state = stateOrNew(itemID: item.itemID, sourceID: item.sourceID, in: context, now: now)
        state.describe(item)
        state.status = .saved
        state.savedAt = now
        let itemID = item.itemID
        let existing = (try? context.fetchCount(FetchDescriptor<SavedItem>(predicate: #Predicate { $0.itemID == itemID }))) ?? 0
        if existing == 0 {
            context.insert(SavedItem(
                itemID: item.itemID,
                sourceID: item.sourceID,
                sourceTitle: sourceTitle,
                title: item.title,
                link: item.link,
                summary: item.summary,
                author: item.author,
                publishedAt: item.publishedAt,
                savedAt: now,
                kind: kind,
                durationSeconds: item.durationSeconds,
                guid: item.guid
            ))
        }
        try? context.save()
    }

    /// Clears the reading history and the post counts behind Feed statistics. Saved items stay, with their state. Headlines and episodes the
    /// reader already dealt with leave the device's cache too. So that the next refresh doesn't add
    /// them again as new, each feed starts over from now, as when it was first followed: items
    /// published before the history was cleared are never added again.
    public static func clearHistory(in context: ModelContext, now: Date = AppClock.now) {
        let saved = Set(((try? context.fetch(FetchDescriptor<SavedItem>())) ?? []).map(\.itemID))
        let states = (try? context.fetch(FetchDescriptor<ItemState>())) ?? []
        var dealtWith: Set<String> = []
        for state in states where !saved.contains(state.itemID) {
            if !state.status.isActive && state.status != .filtered || state.openedAt != nil { dealtWith.insert(state.itemID) }
            context.delete(state)
        }
        if !dealtWith.isEmpty {
            for item in (try? context.fetch(FetchDescriptor<FeedItem>())) ?? [] where dealtWith.contains(item.itemID) {
                context.delete(item)
            }
        }
        for fetch in (try? context.fetch(FetchDescriptor<FetchState>())) ?? [] {
            fetch.backfillCutoff = max(fetch.backfillCutoff ?? now, now)
            fetch.countingSince = now
        }
        for count in (try? context.fetch(FetchDescriptor<PostCount>())) ?? [] { context.delete(count) }
        // Filters still hide what they hid, with fresh records.
        NewsFilters.apply(in: context, now: now)
        try? context.save()
    }

    public static func state(for itemID: String, in context: ModelContext) -> ItemState? {
        var descriptor = FetchDescriptor<ItemState>(predicate: #Predicate { $0.itemID == itemID })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private static func stateOrNew(itemID: String, sourceID: String, in context: ModelContext, now: Date) -> ItemState {
        if let state = state(for: itemID, in: context) { return state }
        let state = ItemState(itemID: itemID, sourceID: sourceID, status: .new, firstShownAt: now)
        context.insert(state)
        return state
    }
}
#endif
