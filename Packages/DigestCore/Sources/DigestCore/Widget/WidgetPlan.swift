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

/// How far the Home Screen widget looks: today, then tomorrow as today empties.
public enum WidgetSpan: Sendable {
    /// Something with a time is still to come or going on today.
    case today
    /// Nothing with a time is left today, so tomorrow joins under it.
    case todayAndTomorrow
    /// The same, in the evening: tomorrow takes over.
    case tomorrow
}

/// What the Home Screen widget shows. It can't scroll, so rows that don't fit are counted. Heights are in
/// lines, one line being a title's.
public enum WidgetPlan {
    /// The height of the label under a title.
    public static let labelHeight = 0.9
    /// The space between rows, and above a group after the first.
    public static let gap = 0.25
    /// From this hour, tomorrow takes over once today's events are over.
    static let eveningHour = 17
    /// When today's to-dos don't all fit, past due ones take at most this many rows.
    static let mostPastDue = 2

    /// All-day events never hold tomorrow back.
    public static func span(_ events: [CalendarEntry], now: Date, calendar: Calendar = .current) -> WidgetSpan {
        let isDone = CalendarAgenda.events(on: now, from: events, calendar: calendar)
            .allSatisfy { $0.label == .allDay || CalendarAgenda.timing(of: $0, now: now) == .past }
        guard isDone else { return .today }
        return calendar.component(.hour, from: now) >= eveningHour ? .tomorrow : .todayAndTomorrow
    }

    /// What is left of today, tomorrow, or both. While only today shows, the footer counts tomorrow's events.
    /// - Parameter lines: the room for the headings and rows. The footer has its own.
    public static func calendar(_ events: [CalendarEntry], now: Date, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<AgendaEvent> {
        let today = CalendarAgenda.events(on: now, from: events, calendar: calendar)
        let tomorrow = CalendarAgenda.events(on: dayAfter(now, calendar), from: events, calendar: calendar)
        func rows(_ events: [AgendaEvent]) -> [WidgetRow<AgendaEvent>] {
            events.map { WidgetRow(entry: $0, label: AgendaFormat.timeColumn($0.label, calendar: calendar, locale: locale)) }
        }
        let left = rows(today.filter { CalendarAgenda.timing(of: $0, now: now) != .past })
        let todayGroup = WidgetGroup(title: "Today", rows: left, note: left.isEmpty ? (today.isEmpty ? "Nothing today." : "Nothing else today.") : nil)
        let tomorrowGroup = WidgetGroup(title: "Tomorrow", rows: rows(tomorrow))

        let groups: [WidgetGroup<AgendaEvent>]
        switch span(events, now: now, calendar: calendar) {
        case .today: groups = [todayGroup]
        case .todayAndTomorrow: groups = [todayGroup, tomorrowGroup]
        case .tomorrow: groups = [WidgetGroup(title: "Tomorrow", rows: tomorrowGroup.rows, note: tomorrow.isEmpty ? "Nothing tomorrow." : nil)]
        }
        let fitted = fit(groups, lines: lines)
        let more = count(groups) - count(fitted)
        let showsTomorrow = fitted.contains { $0.title == tomorrowGroup.title }
        var footer: String?
        if !showsTomorrow, !tomorrow.isEmpty, count(fitted) == left.count {
            footer = "Tomorrow: \(tomorrow.count) \(tomorrow.count == 1 ? "event" : "events")"
        } else if more > 0 {
            footer = "\(more) more \(more == 1 ? "event" : "events")"
        }
        return WidgetColumn(groups: fitted, footer: footer)
    }

    /// Past due, then due today, then tomorrow's when the calendar shows tomorrow. In the evening what is
    /// still open from today comes before past due. Undated to-dos fill any room left. Later days stay in the app.
    public static func todos(_ todos: [TodoEntry], now: Date, span: WidgetSpan, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<TodoEntry> {
        let plan = TodoRules.plan(todos, now: now, showAll: true, calendar: calendar)
        func due(_ day: Date) -> [TodoEntry] { plan.days.first { calendar.isDate($0.day, inSameDayAs: day) }?.items ?? [] }
        func timed(_ todo: TodoEntry) -> WidgetRow<TodoEntry> {
            WidgetRow(entry: todo, label: TodoRules.note(for: todo, now: now, calendar: calendar, locale: locale))
        }
        let pastDue = plan.pastDue.map { WidgetRow(entry: $0, label: "Past due") }
        let anytime = WidgetGroup(title: "Anytime", rows: plan.anytime.map { WidgetRow(entry: $0) })
        let tomorrow = WidgetGroup(title: "Tomorrow", rows: due(dayAfter(now, calendar)).map(timed))

        let dated: [WidgetGroup<TodoEntry>]
        let first: Int
        switch span {
        case .today, .todayAndTomorrow:
            let open = WidgetGroup(title: "To do", rows: pastDue + due(now).map(timed))
            dated = span == .today ? [open] : [open, tomorrow]
            first = pastDue.count
        case .tomorrow:
            let open = due(now).map { WidgetRow(entry: $0, label: "Today") } + pastDue
            dated = [WidgetGroup(title: "Still to do", rows: open), tomorrow]
            first = open.count
        }
        guard count(dated) + anytime.rows.count > 0 else {
            let note = span == .tomorrow ? "Nothing due tomorrow." : "Nothing due today."
            return WidgetColumn(groups: [WidgetGroup(title: "To do", rows: [], note: note)])
        }
        let fitted = fitDated(dated, first: first, lines: lines)
        let more = count(dated) - count(fitted)
        if more > 0 { return WidgetColumn(groups: fitted, footer: "\(more) more to do") }

        // Everything with a date shows, so undated ones take the room left.
        let all = fit(dated + [anytime], lines: lines)
        let waiting = count(dated) + anytime.rows.count - count(all)
        return WidgetColumn(groups: all, footer: waiting > 0 ? "\(waiting) more anytime" : nil)
    }

    // MARK: Private

    /// Fits the groups to the column. The `first` rows come before the rest but never push all of them
    /// out: when not everything fits, they give way until the rest show, down to `mostPastDue`.
    private static func fitDated(_ groups: [WidgetGroup<TodoEntry>], first: Int, lines: Double) -> [WidgetGroup<TodoEntry>] {
        let rest = count(groups) - first
        var best: [WidgetGroup<TodoEntry>] = []
        for kept in stride(from: first, through: 0, by: -1) {
            // Leaves out the last of the first rows.
            var trimmed = groups
            trimmed[0].rows.removeSubrange(kept..<first)
            best = fit(trimmed, lines: lines)
            let shown = count(best) - kept
            if shown >= rest || (kept <= mostPastDue && shown >= 1) { break }
        }
        return best
    }

    /// The groups from the top, as far as they fit. One with no rows and no note is left out.
    private static func fit<Entry>(_ groups: [WidgetGroup<Entry>], lines: Double) -> [WidgetGroup<Entry>] {
        var left = lines
        var fitted: [WidgetGroup<Entry>] = []
        for group in groups where !group.rows.isEmpty || group.note != nil {
            let room = left - 1 - (fitted.isEmpty ? 0 : gap)
            if group.note != nil {
                fitted.append(group)
                left = room - 1
                continue
            }
            // A hair of slack, so rounding never drops a row that fits.
            let shown = (0...group.rows.count).last { height(group.rows.prefix($0)) <= room + 0.01 } ?? 0
            // A heading with nothing under it says nothing.
            guard shown > 0 else { break }
            fitted.append(WidgetGroup(title: group.title, rows: Array(group.rows.prefix(shown))))
            left = room - height(group.rows.prefix(shown))
            if shown < group.rows.count { break }
        }
        return fitted
    }

    private static func height<Entry>(_ rows: ArraySlice<WidgetRow<Entry>>) -> Double {
        rows.reduce(0) { $0 + 1 + ($1.label == nil ? 0 : labelHeight) } + gap * Double(max(rows.count - 1, 0))
    }

    private static func count<Entry>(_ groups: [WidgetGroup<Entry>]) -> Int {
        groups.reduce(0) { $0 + $1.rows.count }
    }

    private static func dayAfter(_ now: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
    }
}
