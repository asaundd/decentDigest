import Foundation

/// An event or to-do in the widget.
public struct WidgetRow<Entry: Sendable & Identifiable>: Sendable, Identifiable {
    public var entry: Entry
    /// Before the title: "9:00a". Nil for one with no set time.
    public var time: String?
    /// What it is listed with: "Past due", "Today", "Tomorrow" or "Anytime".
    var group: String
    /// The label on a thin line above it, when it starts a group further down the list.
    public internal(set) var section: String?
    /// The space above it, or above its label, in lines.
    public internal(set) var above: Double = 0

    public var id: Entry.ID { entry.id }
}

/// One of the widget's two columns: its heading, then its rows.
public struct WidgetColumn<Entry: Sendable & Identifiable>: Sendable {
    public var title: String
    /// Beside the heading, what the first rows are when they aren't today's: "2 past due", "Tomorrow".
    public var aside: String?
    /// Before any rows: "Nothing else today."
    public var note: String?
    public var rows: [WidgetRow<Entry>]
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
/// lines, one line being a row title's.
public enum WidgetPlan {
    /// The height of a column's heading, which is larger than a row's title.
    public static let headingHeight = 1.2
    /// The height of a group's label on its thin line.
    public static let sectionHeight = 0.9
    /// The space between rows.
    static let gap = 0.17
    /// The space above a group's label.
    static let sectionGap = 0.4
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
    /// Tomorrow's come under a label on a thin line, or in the evening the heading says so.
    /// - Parameter lines: the room for the heading and rows. The footer has its own.
    public static func calendar(_ events: [CalendarEntry], now: Date, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<AgendaEvent> {
        let today = CalendarAgenda.events(on: now, from: events, calendar: calendar)
        func row(_ event: AgendaEvent, _ group: String) -> WidgetRow<AgendaEvent> {
            WidgetRow(entry: event, time: event.label == .allDay ? nil : AgendaFormat.timeColumn(event.label, calendar: calendar, locale: locale), group: group)
        }
        var left = today.filter { CalendarAgenda.timing(of: $0, now: now) != .past }.map { row($0, Group.today) }
        let tomorrow = CalendarAgenda.events(on: dayAfter(now, calendar), from: events, calendar: calendar).map { row($0, Group.tomorrow) }

        let span = Self.span(events, now: now, calendar: calendar)
        if span == .tomorrow { left = [] }
        let note: String? = if !left.isEmpty {
            nil
        } else if span == .tomorrow {
            tomorrow.isEmpty ? "Nothing tomorrow." : nil
        } else {
            today.isEmpty ? "Nothing today." : "Nothing else today."
        }
        let rows = span == .today ? left : left + tomorrow
        let fitted = fit(rows, note: note, lines: lines)
        let more = rows.count - fitted.count
        var footer: String?
        if fitted.count == left.count, !tomorrow.isEmpty {
            footer = "Tomorrow: \(tomorrow.count) \(tomorrow.count == 1 ? "event" : "events")"
        } else if more > 0 {
            footer = "\(more) more \(more == 1 ? "event" : "events")"
        }
        let aside = note == nil && fitted.first?.group == Group.tomorrow ? Group.tomorrow : nil
        return WidgetColumn(title: "Calendar", aside: aside, note: note, rows: fitted, footer: footer)
    }

    /// Past due, then due today, then tomorrow's when the calendar shows tomorrow. Undated to-dos fill any
    /// room left. Later days stay in the app.
    public static func todos(_ todos: [TodoEntry], now: Date, span: WidgetSpan, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<TodoEntry> {
        let plan = TodoRules.plan(todos, now: now, showAll: true, calendar: calendar)
        func due(_ day: Date, _ group: String) -> [WidgetRow<TodoEntry>] {
            let items = plan.days.first { calendar.isDate($0.day, inSameDayAs: day) }?.items ?? []
            return items.map { WidgetRow(entry: $0, time: TodoRules.note(for: $0, now: now, calendar: calendar, locale: locale), group: group) }
        }
        let pastDue = plan.pastDue.map { WidgetRow(entry: $0, group: Group.pastDue) }
        let anytime = plan.anytime.map { WidgetRow(entry: $0, group: Group.anytime) }
        let dated = pastDue + due(now, Group.today) + (span == .today ? [] : due(dayAfter(now, calendar), Group.tomorrow))

        let title = "To do"
        guard !dated.isEmpty || !anytime.isEmpty else {
            return WidgetColumn(title: title, note: span == .tomorrow ? "Nothing due tomorrow." : "Nothing due today.", rows: [])
        }
        func aside(_ rows: [WidgetRow<TodoEntry>]) -> String? {
            guard let first = rows.first?.group, first != Group.today else { return nil }
            return first == Group.pastDue ? "\(pastDue.count) past due" : first
        }
        let fitted = fitDated(dated, pastDue: pastDue.count, lines: lines)
        let more = dated.count - fitted.count
        if more > 0 { return WidgetColumn(title: title, aside: aside(fitted), rows: fitted, footer: "\(more) more to do") }

        // Everything with a date shows, so undated ones take the room left.
        let all = fit(dated + anytime, lines: lines)
        let waiting = dated.count + anytime.count - all.count
        return WidgetColumn(title: title, aside: aside(all), rows: all, footer: waiting > 0 ? "\(waiting) more anytime" : nil)
    }

    // MARK: Private

    private enum Group {
        static let pastDue = "Past due"
        static let today = "Today"
        static let tomorrow = "Tomorrow"
        static let anytime = "Anytime"
    }

    /// Fits the rows to the column. Past due ones come first but never push all of the rest out: when not
    /// everything fits, they give way until the rest show, down to `mostPastDue`.
    private static func fitDated(_ rows: [WidgetRow<TodoEntry>], pastDue: Int, lines: Double) -> [WidgetRow<TodoEntry>] {
        let rest = rows.count - pastDue
        var best: [WidgetRow<TodoEntry>] = []
        for kept in stride(from: pastDue, through: 0, by: -1) {
            // Leaves out the last of the past due ones.
            best = fit(Array(rows.prefix(kept) + rows.dropFirst(pastDue)), lines: lines)
            let shown = best.count - kept
            if shown >= rest || (kept <= mostPastDue && shown >= 1) { break }
        }
        return best
    }

    /// The rows from the top, as far as they fit under the heading and any note, each with its space above.
    /// A group is labeled only below something else, never at the top of the list.
    private static func fit<Entry>(_ rows: [WidgetRow<Entry>], note: String? = nil, lines: Double) -> [WidgetRow<Entry>] {
        var left = lines - headingHeight - (note == nil ? 0 : 1)
        var fitted: [WidgetRow<Entry>] = []
        for var row in rows {
            if !fitted.isEmpty || note != nil {
                let startsGroup = fitted.last?.group != row.group
                row.section = startsGroup ? row.group : nil
                row.above = startsGroup ? sectionGap : gap
            }
            left -= row.above + (row.section == nil ? 0 : sectionHeight) + 1
            // A hair of slack, so rounding never drops a row that fits.
            guard left >= -0.01 else { break }
            fitted.append(row)
        }
        return fitted
    }

    private static func dayAfter(_ now: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
    }
}
