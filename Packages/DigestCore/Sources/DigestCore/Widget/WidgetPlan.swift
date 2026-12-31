import Foundation

/// An event or to-do in the widget, with the small gray label under its title.
public struct WidgetRow<Entry: Sendable & Identifiable>: Sendable, Identifiable {
    public var entry: Entry
    /// The time, "All day", "Past due" or "Today". Nil when there is nothing to add.
    public var label: String?

    public var id: Entry.ID { entry.id }
}

/// A heading and the rows under it.
public struct WidgetGroup<Entry: Sendable & Identifiable>: Sendable, Identifiable {
    public var title: String
    public var rows: [WidgetRow<Entry>]
    /// In place of rows, when there are none: "Nothing else today."
    public var note: String?

    public var id: String { title }
}

/// One of the widget's two columns.
public struct WidgetColumn<Entry: Sendable & Identifiable>: Sendable {
    public var groups: [WidgetGroup<Entry>]
    /// Counts what isn't shown, at the foot of the column: "2 more events", "Tomorrow: 3 events".
    public var footer: String?
}

/// What the Home Screen widget shows: today, until its last event is over in the evening, then tomorrow.
/// It can't scroll, so rows that don't fit are counted. Heights are in lines, one line being a title's.
public enum WidgetPlan {
    /// The height of the label under a title.
    public static let labelHeight = 0.8
    /// The space between rows, and above a group after the first.
    public static let gap = 0.25
    /// From this hour, the widget turns to tomorrow once today's events are over.
    static let eveningHour = 17
    /// When today's to-dos don't all fit, past due ones take at most this many rows.
    static let mostPastDue = 2

    /// True in the evening, once nothing with a time is left today. All-day events don't hold it back.
    public static func showsTomorrow(_ events: [CalendarEntry], now: Date, calendar: Calendar = .current) -> Bool {
        guard calendar.component(.hour, from: now) >= eveningHour else { return false }
        return CalendarAgenda.events(on: now, from: events, calendar: calendar)
            .allSatisfy { $0.label == .allDay || CalendarAgenda.timing(of: $0, now: now) == .past }
    }

    /// What is left of today, with a count of tomorrow's events under it, or tomorrow.
    /// - Parameter lines: the room for the headings and rows. The footer has its own.
    public static func calendar(_ events: [CalendarEntry], now: Date, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<AgendaEvent> {
        let today = CalendarAgenda.events(on: now, from: events, calendar: calendar)
        let tomorrow = CalendarAgenda.events(on: dayAfter(now, calendar), from: events, calendar: calendar)
        let turned = showsTomorrow(events, now: now, calendar: calendar)
        let left = turned ? tomorrow : today.filter { CalendarAgenda.timing(of: $0, now: now) != .past }
        let rows = left.map { WidgetRow(entry: $0, label: AgendaFormat.timeColumn($0.label, calendar: calendar, locale: locale)) }

        let shown = fitting(rows, lines: lines - 1)
        let note = turned ? "Nothing tomorrow." : today.isEmpty ? "Nothing today." : "Nothing else today."
        let group = WidgetGroup(title: turned ? "Tomorrow" : "Today", rows: Array(rows.prefix(shown)), note: rows.isEmpty ? note : nil)
        var footer: String?
        if shown < rows.count {
            footer = "\(rows.count - shown) more \(plural("event", rows.count - shown))"
        } else if !turned, !tomorrow.isEmpty {
            footer = "Tomorrow: \(tomorrow.count) \(plural("event", tomorrow.count))"
        }
        return WidgetColumn(groups: [group], footer: footer)
    }

    /// Past due, then due today. Once the widget has turned to tomorrow, what is still open from today
    /// comes first, then past due, then tomorrow's. Undated to-dos and later days stay in the app.
    public static func todos(_ todos: [TodoEntry], now: Date, showsTomorrow: Bool, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<TodoEntry> {
        let plan = TodoRules.plan(todos, now: now, showAll: true, calendar: calendar)
        func due(_ day: Date) -> [TodoEntry] { plan.days.first { calendar.isDate($0.day, inSameDayAs: day) }?.items ?? [] }
        func timed(_ todo: TodoEntry) -> WidgetRow<TodoEntry> {
            WidgetRow(entry: todo, label: TodoRules.note(for: todo, now: now, calendar: calendar, locale: locale))
        }
        let pastDue = plan.pastDue.map { WidgetRow(entry: $0, label: "Past due") }
        guard showsTomorrow else {
            let today = due(now).map(timed)
            return column([("To do", pastDue + today)], first: pastDue.count, lines: lines, empty: ("To do", "Nothing due today."))
        }
        let open = due(now).map { WidgetRow(entry: $0, label: "Today") } + pastDue
        let tomorrow = due(dayAfter(now, calendar)).map(timed)
        return column([("Still to do", open), ("Tomorrow", tomorrow)], first: open.count, lines: lines, empty: ("To do", "Nothing due tomorrow."))
    }

    // MARK: Private

    /// Fits the groups to the column. The `first` rows come before the rest but never push all of them
    /// out: when not everything fits, they give way until the rest show, down to `mostPastDue`.
    private static func column(_ groups: [(title: String, rows: [WidgetRow<TodoEntry>])], first: Int, lines: Double, empty: (title: String, note: String)) -> WidgetColumn<TodoEntry> {
        let total = groups.reduce(0) { $0 + $1.rows.count }
        guard total > 0 else { return WidgetColumn(groups: [WidgetGroup(title: empty.title, rows: [], note: empty.note)]) }
        var best: [WidgetGroup<TodoEntry>] = []
        for kept in stride(from: first, through: 0, by: -1) {
            // Leaves out the last of the first rows.
            var trimmed = groups
            trimmed[0].rows.removeSubrange(kept..<first)
            best = fit(trimmed, lines: lines)
            let rest = best.reduce(0) { $0 + $1.rows.count } - kept
            if rest >= total - first || (kept <= mostPastDue && rest >= 1) { break }
        }
        let more = total - best.reduce(0) { $0 + $1.rows.count }
        return WidgetColumn(groups: best, footer: more > 0 ? "\(more) more to do" : nil)
    }

    private static func fit(_ groups: [(title: String, rows: [WidgetRow<TodoEntry>])], lines: Double) -> [WidgetGroup<TodoEntry>] {
        var left = lines
        var fitted: [WidgetGroup<TodoEntry>] = []
        for group in groups where !group.rows.isEmpty {
            let room = left - 1 - (fitted.isEmpty ? 0 : gap)
            let shown = fitting(group.rows, lines: room)
            // A heading with nothing under it says nothing.
            guard shown > 0 else { break }
            fitted.append(WidgetGroup(title: group.title, rows: Array(group.rows.prefix(shown))))
            left = room - height(group.rows.prefix(shown))
            if shown < group.rows.count { break }
        }
        return fitted
    }

    /// How many rows fit under a heading, from the top.
    private static func fitting<Entry>(_ rows: [WidgetRow<Entry>], lines: Double) -> Int {
        // A hair of slack, so rounding never drops a row that fits.
        (0...rows.count).last { height(rows.prefix($0)) <= lines + 0.01 } ?? 0
    }

    private static func height<Entry>(_ rows: ArraySlice<WidgetRow<Entry>>) -> Double {
        rows.reduce(0) { $0 + 1 + ($1.label == nil ? 0 : labelHeight) } + gap * Double(max(rows.count - 1, 0))
    }

    private static func dayAfter(_ now: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
    }

    private static func plural(_ noun: String, _ count: Int) -> String { count == 1 ? noun : noun + "s" }
}
