import Foundation

/// An event or to-do in the widget, with the small gray label under its title.
public struct WidgetRow<Entry: Sendable & Identifiable>: Sendable, Identifiable {
    public var entry: Entry
    /// The time, "All day tomorrow", "Past due" or "Anytime". Nil when there is nothing to add.
    public var label: String?
    /// The first of tomorrow's events, set apart by a wider space.
    var startsTomorrow = false
    /// The space above it, in lines.
    public internal(set) var above: Double = 0

    public var id: Entry.ID { entry.id }
}

/// One of the widget's two columns: its heading, then its rows.
public struct WidgetColumn<Entry: Sendable & Identifiable>: Sendable {
    public var title: String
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
    /// The height of the label under a title.
    public static let labelHeight = 0.9
    /// The space between rows.
    static let gap = 0.35
    /// The space between today's events and tomorrow's.
    static let dayGap = 0.9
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
    /// Tomorrow's come after a wider space, and after "Nothing else today." when nothing of today is above
    /// them, so their times are never taken for today's.
    /// - Parameter lines: the room for the heading and rows. The footer has its own.
    public static func calendar(_ events: [CalendarEntry], now: Date, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<AgendaEvent> {
        let today = CalendarAgenda.events(on: now, from: events, calendar: calendar)
        func row(_ event: AgendaEvent) -> WidgetRow<AgendaEvent> {
            WidgetRow(entry: event, label: AgendaFormat.timeColumn(event.label, calendar: calendar, locale: locale))
        }
        var left = today.filter { CalendarAgenda.timing(of: $0, now: now) != .past }.map(row)
        var tomorrow = CalendarAgenda.events(on: dayAfter(now, calendar), from: events, calendar: calendar).map { event in
            event.label == .allDay ? WidgetRow(entry: event, label: "All day tomorrow") : row(event)
        }
        if !tomorrow.isEmpty { tomorrow[0].startsTomorrow = true }

        let span = Self.span(events, now: now, calendar: calendar)
        if span == .tomorrow { left = [] }
        let note: String? = if !left.isEmpty {
            nil
        } else if span == .tomorrow {
            tomorrow.isEmpty ? "Nothing tomorrow." : "Nothing else today."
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
        return WidgetColumn(title: "Calendar", note: note, rows: fitted, footer: footer)
    }

    /// Past due, then due today, then tomorrow's when the calendar shows tomorrow. In the evening what is
    /// still open from today comes before past due. Undated to-dos fill any room left. Later days stay in
    /// the app. The label under each says which it is.
    public static func todos(_ todos: [TodoEntry], now: Date, span: WidgetSpan, lines: Double, calendar: Calendar = .current, locale: Locale = .current) -> WidgetColumn<TodoEntry> {
        let plan = TodoRules.plan(todos, now: now, showAll: true, calendar: calendar)
        func due(_ day: Date) -> [TodoEntry] { plan.days.first { calendar.isDate($0.day, inSameDayAs: day) }?.items ?? [] }
        func time(_ todo: TodoEntry) -> String? { TodoRules.note(for: todo, now: now, calendar: calendar, locale: locale) }
        let pastDue = plan.pastDue.map { WidgetRow(entry: $0, label: "Past due") }
        let anytime = plan.anytime.map { WidgetRow(entry: $0, label: "Anytime") }
        let tomorrow = due(dayAfter(now, calendar)).map { todo in
            WidgetRow(entry: todo, label: time(todo).map { "Tomorrow \($0)" } ?? "Tomorrow")
        }

        let dated: [WidgetRow<TodoEntry>]
        let first: Int
        switch span {
        case .today, .todayAndTomorrow:
            let open = pastDue + due(now).map { WidgetRow(entry: $0, label: time($0)) }
            dated = span == .today ? open : open + tomorrow
            first = pastDue.count
        case .tomorrow:
            let open = due(now).map { WidgetRow(entry: $0, label: "Today") } + pastDue
            dated = open + tomorrow
            first = open.count
        }
        let title = "To do"
        guard !dated.isEmpty || !anytime.isEmpty else {
            return WidgetColumn(title: title, note: span == .tomorrow ? "Nothing due tomorrow." : "Nothing due today.", rows: [])
        }
        let fitted = fitDated(dated, first: first, lines: lines)
        let more = dated.count - fitted.count
        if more > 0 { return WidgetColumn(title: title, rows: fitted, footer: "\(more) more to do") }

        // Everything with a date shows, so undated ones take the room left.
        let all = fit(dated + anytime, lines: lines)
        let waiting = dated.count + anytime.count - all.count
        return WidgetColumn(title: title, rows: all, footer: waiting > 0 ? "\(waiting) more anytime" : nil)
    }

    // MARK: Private

    /// Fits the rows to the column. The `first` rows come before the rest but never push all of them
    /// out: when not everything fits, they give way until the rest show, down to `mostPastDue`.
    private static func fitDated(_ rows: [WidgetRow<TodoEntry>], first: Int, lines: Double) -> [WidgetRow<TodoEntry>] {
        let rest = rows.count - first
        var best: [WidgetRow<TodoEntry>] = []
        for kept in stride(from: first, through: 0, by: -1) {
            // Leaves out the last of the first rows.
            best = fit(Array(rows.prefix(kept) + rows.dropFirst(first)), lines: lines)
            let shown = best.count - kept
            if shown >= rest || (kept <= mostPastDue && shown >= 1) { break }
        }
        return best
    }

    /// The rows from the top, as far as they fit under the heading and any note, each with its space above.
    private static func fit<Entry>(_ rows: [WidgetRow<Entry>], note: String? = nil, lines: Double) -> [WidgetRow<Entry>] {
        var left = lines - headingHeight - (note == nil ? 0 : 1)
        var fitted: [WidgetRow<Entry>] = []
        for var row in rows {
            if !fitted.isEmpty || note != nil { row.above = row.startsTomorrow ? dayGap : gap }
            left -= row.above + 1 + (row.label == nil ? 0 : labelHeight)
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
