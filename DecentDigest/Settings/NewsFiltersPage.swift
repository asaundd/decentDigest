import DigestCore
import SwiftData
import SwiftUI

/// Settings › News filters: searches that hide news items, for every site or just one. While one is
/// being written, the page shows what it would hide right now.
struct NewsFiltersPage: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \NewsFilter.createdAt) private var filters: [NewsFilter]
    @Query(sort: \Source.title) private var sources: [Source]
    @Query(filter: #Predicate<ItemState> { $0.statusRaw == "filtered" }) private var hidden: [ItemState]

    @State private var draft: Draft?
    /// The news items on the device when the editor opened, to try the filter on.
    @State private var candidates: [Candidate] = []
    @FocusState private var isTyping: Bool

    /// Titles listed under the count of what a filter would hide.
    private static let previewCount = 5

    private struct Draft {
        /// The filter being changed; nil for a new one.
        var filter: NewsFilter?
        var query = ""
        var feedKey: String?
    }

    private struct Candidate {
        var feedKey: String
        var text: FilterQuery.Text
    }

    private var news: [Source] { sources.filter { $0.kind == SourceKind.news.rawValue } }

    var body: some View {
        SettingsPage(title: "News filters", subtitle: "Hide news items you never want to see, by the words in their title or summary.") {
            if draft != nil {
                editor
            } else {
                list
            }
            PlainRule(spacing: 20)
            help
        }
    }

    // MARK: The list

    @ViewBuilder
    private var list: some View {
        ForEach(filters) { filter in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button { edit(filter) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(filter.query)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.ink)
                        Text("\(siteName(filter.feedKey)) · \(hiddenCount(filter)) hidden in the last \(FeedStats.days) days")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StillButtonStyle())
                .accessibilityHint("Changes this filter")
                QuietLink("Remove") { remove(filter) }
                    .accessibilityLabel("Remove the filter \(filter.query)")
            }
            .padding(.vertical, 10)
            SettingsDivider()
        }
        TextLink("Add a filter") { edit(nil) }
            .padding(.top, filters.isEmpty ? 0 : 12)
    }

    private func siteName(_ feedKey: String?) -> String {
        guard let feedKey else { return "All sites" }
        return news.first { Following.key(for: $0.feedURL) == feedKey }?.title ?? "A site you don’t follow"
    }

    private func hiddenCount(_ filter: NewsFilter) -> Int {
        let start = FeedStats.start(now: AppClock.now)
        let site = filter.feedKey.map { key in Set(news.filter { Following.key(for: $0.feedURL) == key }.map(\.id)) }
        return hidden.count { state in
            state.filterQuery == filter.query && (state.filteredAt ?? .distantPast) >= start && (site?.contains(state.sourceID) ?? true)
        }
    }

    // MARK: The editor

    private var queryBinding: Binding<String> {
        Binding(get: { draft?.query ?? "" }, set: { typed in
            // The box grows onto more lines, where return would add one: it puts the keyboard away instead.
            if typed.contains(where: \.isNewline) { isTyping = false }
            draft?.query = typed.replacingOccurrences(of: "\n", with: "")
        })
    }

    private var feedBinding: Binding<String?> {
        Binding(get: { draft?.feedKey }, set: { draft?.feedKey = $0 })
    }

    private var editor: some View {
        let result = parsed
        return VStack(alignment: .leading, spacing: 0) {
            TextField(text: queryBinding, prompt: Text("Words to hide").foregroundStyle(Theme.secondary), axis: .vertical) {
                Text("Words to hide")
            }
            .lineLimit(1...5)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($isTyping)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Theme.fieldFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 4) {
                Text("Applies to")
                    .foregroundStyle(Theme.secondary)
                Picker("Applies to", selection: feedBinding) {
                    Text("All sites").tag(String?.none)
                    ForEach(news) { source in
                        Text(source.title).tag(String?.some(Following.key(for: source.feedURL)))
                    }
                    // A filter for a site no longer followed keeps its choice.
                    if let key = draft?.feedKey, !news.contains(where: { Following.key(for: $0.feedURL) == key }) {
                        Text(siteName(key)).tag(String?.some(key))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Theme.accent)
            }
            .font(.subheadline)
            .padding(.top, 8)

            preview(result)
                .padding(.top, 8)

            PrimaryButton(title: "Save filter", isEnabled: (try? result.get()) != nil, action: save)
                .padding(.top, 20)
            Button { close() } label: {
                Text("Cancel")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
    }

    private var parsed: Result<FilterQuery, FilterQuery.Problem> {
        do throws(FilterQuery.Problem) {
            return .success(try FilterQuery(draft?.query ?? ""))
        } catch {
            return .failure(error)
        }
    }

    @ViewBuilder
    private func preview(_ result: Result<FilterQuery, FilterQuery.Problem>) -> some View {
        switch result {
        case .failure(let problem):
            note(problem.message)
        case .success(let query):
            let inScope = candidates.filter { draft?.feedKey == nil || $0.feedKey == draft?.feedKey }
            let matches = inScope.filter { query.matches($0.text) }
            if matches.isEmpty {
                note("Nothing on this device matches right now. New items that match will be hidden.")
            } else {
                note("Matches \(matches.count) of the \(inScope.count) news items on this device:")
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(matches.prefix(Self.previewCount).enumerated()), id: \.offset) { _, match in
                        DashLine(match.text.title)
                    }
                    if matches.count > Self.previewCount {
                        Text("and \(matches.count - Self.previewCount) more")
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.itemInk)
                .padding(.top, 6)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Help

    private var help: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How to write one")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.secondary)
                .accessibilityAddTraits(.isHeader)
            example("video*", "Any word that starts with video. Without the *, only that exact word.")
            example("\"drug development\"", "An exact phrase.")
            example("webinar OR sponsored", "Either word. Words side by side must all be there.")
            example("drug* NOT (policy OR pricing)", "Leaves out exceptions. Parentheses group words.")
            example("title:watch", "Looks in one place: title:, summary:, author:, or tag: (the site’s own categories).")
            example("link:youtube.com", "Part of the item’s web address.")
            example("type:link", "Items with only a title. Also type:summary, type:excerpt, and type:full.")
            note("Items you’ve opened or saved are never hidden. Remove a filter and the items it hid come back, if they’re less than a week old.")
        }
    }

    private func example(_ query: String, _ meaning: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(query)
                .foregroundStyle(Theme.itemInk)
            Text(meaning)
                .foregroundStyle(Theme.secondary)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    // MARK: Changes

    private func edit(_ filter: NewsFilter?) {
        let keys = Dictionary(news.map { ($0.id, Following.key(for: $0.feedURL)) }, uniquingKeysWith: { first, _ in first })
        let items = (try? context.fetch(FetchDescriptor<FeedItem>(sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]))) ?? []
        candidates = items.compactMap { item in
            keys[item.sourceID].map { Candidate(feedKey: $0, text: item.filterText) }
        }
        draft = Draft(filter: filter, query: filter?.query ?? "", feedKey: filter?.feedKey)
        // Once the box is on the page.
        if filter == nil { Task { isTyping = true } }
    }

    private func save() {
        guard let draft, let query = try? parsed.get() else { return }
        if let filter = draft.filter {
            filter.query = query.source
            filter.feedKey = draft.feedKey
        } else {
            context.insert(NewsFilter(query: query.source, feedKey: draft.feedKey))
        }
        apply()
        close()
    }

    private func remove(_ filter: NewsFilter) {
        context.delete(filter)
        apply()
    }

    private func apply() {
        NewsFilters.apply(in: context)
        try? context.save()
    }

    private func close() {
        isTyping = false
        draft = nil
        candidates = []
    }
}
