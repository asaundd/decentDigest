import Foundation

/// A day or group in one of the widget's two lists.
public struct WidgetGroup<Item: Sendable & Identifiable>: Sendable, Identifiable {
    public var title: String
    public var items: [Item]
    /// Items left out for want of room, said as "2 more". Only for what is due now: today and past due.
    public var more = 0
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

    /// What is left of today, then the next two days that have anything. Events that are over leave.
    public static func calendar(_ events: [CalendarEntry], now: Date, rows: Double, calendar: Calendar = .current, locale: Locale = .current) -> [WidgetGroup<AgendaEvent>] {
        let week = CalendarAgenda.week(events, now: now, calendar: calendar)
        let today = week.first?.items ?? []
        let left = today.filter { CalendarAgenda.timing(of: $0, now: now) != .past }
        var sections = [Section(title: "Today", items: left, saysMore: true, note: today.isEmpty ? "Nothing today." : "Nothing else today.")]
        sections += later(week.dropFirst(), now: now, calendar: calendar, locale: locale)
        return fit(sections, rows: rows)
    }

    /// Past due, today, the next two days that have anything, then Anytime, in the app's order.
    public static func todos(_ todos: [TodoEntry], now: Date, rows: Double, calendar: Calendar = .current, locale: Locale = .current) -> [WidgetGroup<TodoEntry>] {
        let plan = TodoRules.plan(todos, now: now, showAll: true, calendar: calendar)
        let days = plan.days.map { (day: $0.day, items: $0.items) }
        let isToday = { (day: Date) in calendar.isDate(day, inSameDayAs: now) }
        var sections = [Section(title: "Past due", items: plan.pastDue, mostRows: pastDueRows, saysMore: true)]
        sections.append(Section(title: "To do today", items: days.first { isToday($0.day) }?.items ?? [], saysMore: true))
        sections += later(days.filter { !isToday($0.day) }[...], now: now, calendar: calendar, locale: locale)
        sections.append(Section(title: "Anytime", items: plan.anytime))
        let groups = fit(sections, rows: rows)
        return groups.isEmpty ? [WidgetGroup(title: "To do", items: [], note: "Nothing to do.")] : groups
    }

    // MARK: Private

    struct Section<Item: Sendable & Identifiable> {
        var title: String
        var items: [Item]
        var mostRows: Int?
        var saysMore = false
        /// Shown when there are no items; without one the section is left out.
        var note: String?
    }

    private static func later<Item>(_ days: ArraySlice<(day: Date, items: [Item])>, now: Date, calendar: Calendar, locale: Locale) -> [Section<Item>] {
        days.filter { !$0.items.isEmpty }
            .prefix(DayPlanner.maxDays - 1)
            .map { Section(title: AgendaFormat.dayName($0.day, now: now, calendar: calendar, locale: locale), items: $0.items) }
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
            if section.saysMore, shown < section.items.count, room >= 2 {
                shown = room - 1
                more = section.items.count - shown
            }
            groups.append(WidgetGroup(title: section.title, items: Array(section.items.prefix(shown)), more: more))
            left -= heading + Double(shown + (more > 0 ? 1 : 0))
        }
        return groups
    }
}
