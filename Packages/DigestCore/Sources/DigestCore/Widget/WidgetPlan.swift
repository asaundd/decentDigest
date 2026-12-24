import Foundation

/// A day or group in one of the widget's two lists.
public struct WidgetGroup<Item: Sendable & Identifiable>: Sendable, Identifiable {
    public var title: String
    public var items: [Item]
    /// Items left out for want of room, said as "2 more".
    public var more = 0
    /// With room for a single row, it goes to an item and the count sits beside the group's name.
    public var saysMoreBesideTitle = false
    /// In place of items, when there are none: "Nothing else today."
    public var note: String?

    public var id: String { title }
}

/// Which events and to-dos fit in the widget, which can't scroll. Space is counted in rows: a group's
/// name takes one, each item takes one, and a group after the first sits a little further down.
public enum WidgetPlan {
    /// The space above each group after the first, in rows.
    public static let gap = 0.2
    /// Past due takes at most this many rows, so old to-dos never push today's out.
    static let pastDueRows = 3

    /// What is left of today, then every day this week that has anything, as far as there is room.
    /// Events that are over leave.
    public static func calendar(_ events: [CalendarEntry], now: Date, rows: Double, calendar: Calendar = .current, locale: Locale = .current) -> [WidgetGroup<AgendaEvent>] {
        let week = CalendarAgenda.week(events, now: now, calendar: calendar)
        let today = week.first?.items ?? []
        let left = today.filter { CalendarAgenda.timing(of: $0, now: now) != .past }
        var sections = [Section(title: "Today", items: left, note: today.isEmpty ? "Nothing today." : "Nothing else today.")]
        sections += later(week.dropFirst(), now: now, calendar: calendar, locale: locale)
        return fit(sections, rows: rows)
    }

    /// Past due, today, the next two days that have anything, then Anytime, in the app's order. The rest
    /// of the week joins before Anytime only when everything fits, so it never pushes an undated to-do out.
    public static func todos(_ todos: [TodoEntry], now: Date, rows: Double, calendar: Calendar = .current, locale: Locale = .current) -> [WidgetGroup<TodoEntry>] {
        let plan = TodoRules.plan(todos, now: now, showAll: true, calendar: calendar)
        let days = plan.days.map { (day: $0.day, items: $0.items) }
        let isToday = { (day: Date) in calendar.isDate(day, inSameDayAs: now) }
        var sections = [Section(title: "Past due", items: plan.pastDue, mostRows: pastDueRows)]
        sections.append(Section(title: "To do today", items: days.first { isToday($0.day) }?.items ?? []))
        let ahead = later(days.filter { !isToday($0.day) }[...], now: now, calendar: calendar, locale: locale)
        let anytime = [Section(title: "Anytime", items: plan.anytime)]
        let week = sections + ahead + anytime
        let fits = height(week) <= rows + 0.01
        let groups = fit(fits ? week : sections + ahead.prefix(DayPlanner.maxDays - 1) + anytime, rows: rows)
        return groups.isEmpty ? [WidgetGroup(title: "To do", items: [], note: "Nothing to do.")] : groups
    }

    // MARK: Private

    struct Section<Item: Sendable & Identifiable> {
        var title: String
        var items: [Item]
        var mostRows: Int?
        /// Shown when there are no items; without one the section is left out.
        var note: String?
    }

    private static func later<Item>(_ days: ArraySlice<(day: Date, items: [Item])>, now: Date, calendar: Calendar, locale: Locale) -> [Section<Item>] {
        days.filter { !$0.items.isEmpty }
            .map { Section(title: AgendaFormat.dayName($0.day, now: now, calendar: calendar, locale: locale), items: $0.items) }
    }

    /// The rows it takes to show everything.
    private static func height<Item>(_ sections: [Section<Item>]) -> Double {
        let shown = sections.filter { !$0.items.isEmpty }
        return shown.reduce(-gap) { $0 + 1 + gap + Double(min($1.items.count, $1.mostRows ?? .max)) }
    }

    static func fit<Item>(_ sections: [Section<Item>], rows: Double) -> [WidgetGroup<Item>] {
        var left = rows
        var groups: [WidgetGroup<Item>] = []
        for section in sections where !section.items.isEmpty || section.note != nil {
            let heading = groups.isEmpty ? 1 : 1 + gap
            // A hair of slack, so rounding never drops a row that fits.
            var room = Int((left - heading + 0.01).rounded(.down))
            if let most = section.mostRows { room = min(room, most) }
            // A name with nothing under it says nothing.
            guard room >= 1 else { break }
            guard !section.items.isEmpty else {
                groups.append(WidgetGroup(title: section.title, items: [], note: section.note))
                left -= heading + 1
                continue
            }
            var shown = min(room, section.items.count)
            var more = 0
            let besideTitle = room == 1
            if shown < section.items.count {
                if !besideTitle { shown = room - 1 }
                more = section.items.count - shown
            }
            groups.append(WidgetGroup(title: section.title, items: Array(section.items.prefix(shown)), more: more, saysMoreBesideTitle: besideTitle))
            left -= heading + Double(shown + (more > 0 && !besideTitle ? 1 : 0))
        }
        return groups
    }
}
