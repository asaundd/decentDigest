import DigestCore
import SwiftUI
import WidgetKit

/// Chooses the look: paper or dark as set under Edit Widget, or clear and tinted when the reader's
/// Home Screen is.
struct DigestWidgetView: View {
    var entry: DigestEntry

    @Environment(\.colorScheme) private var deviceScheme

    private var scheme: ColorScheme {
        switch entry.background {
        case .automatic: deviceScheme
        case .paper: .light
        case .dark: .dark
        }
    }

    var body: some View {
        DigestWidgetContent(entry: entry)
            // The widget can't scroll or grow, so text stops growing where the lists would get too short.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .environment(\.colorScheme, scheme)
            // iOS takes this away for the clear and tinted looks.
            .containerBackground(for: .widget) {
                Theme.page.environment(\.colorScheme, scheme)
            }
    }
}

private struct DigestWidgetContent: View {
    var entry: DigestEntry

    @Environment(\.widgetRenderingMode) private var renderingMode
    /// The height of a one-line event or to-do title, the same size as the weather sentence.
    @ScaledMetric(relativeTo: .footnote) private var line: CGFloat = 18

    private static let margin: CGFloat = 20
    private static let columnGap: CGFloat = 20
    /// Between the short rule and what is above and below it.
    private static let ruleGap: CGFloat = 12
    /// How far items sit in from the group name above them.
    private static let itemIndent: CGFloat = 6

    /// Clear or tinted: iOS drops every color and keeps only how see-through each part is.
    private var isGlass: Bool { renderingMode != .fullColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if entry.content.isSetUp {
                Group {
                    top
                    Rectangle()
                        .fill(tone(Theme.ink))
                        .frame(width: 40, height: 1)
                        .padding(.top, Self.ruleGap)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Self.margin)
                // The columns reach the widget's edges, so a tap on their blank space is theirs too.
                GeometryReader { space in
                    lists(height: space.size.height)
                }
            } else {
                Text("Open Decent digest to fill in this widget.")
                    .font(.subheadline)
                    .foregroundStyle(tone(Theme.secondary, 0.75))
                    .padding(.horizontal, Self.margin)
            }
        }
        .foregroundStyle(tone(Theme.ink))
        .padding(.top, Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Blank space outside the columns is around the weather.
        .widgetURL(entry.content.isSetUp && entry.content.showsWeather ? WidgetLink.weather.url : nil)
    }

    /// A color from the page, or on glass, white at the given strength.
    private func tone(_ color: Color, _ glass: Double = 1) -> Color {
        isGlass ? .white.opacity(glass) : color
    }

    // MARK: Weather

    @ViewBuilder
    private var top: some View {
        if entry.content.showsWeather, let report = entry.content.report?.asOf(entry.date) {
            weather(report, unit: .current())
        } else {
            // With no weather, the weekday opens the widget, as it does the digest.
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.date, format: .dateTime.weekday(.wide))
                    .font(.custom(Theme.serifFamily, size: 34, relativeTo: .largeTitle))
                    .widgetAccentable()
                // The calendar column is headed by the date.
                if entry.content.events == nil {
                    Text(entry.date, format: .dateTime.month(.wide).day())
                        .font(.footnote)
                        .foregroundStyle(tone(Theme.secondary, 0.75))
                }
            }
        }
    }

    private func weather(_ report: WeatherReport, unit: TemperatureUnit) -> some View {
        let alerts = report.alertLine(now: entry.date)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                Link(destination: WidgetLink.app(.weather).url) {
                    Text(unit.degrees(report.temperature))
                        .font(.custom(Theme.serifFamily, size: 48, relativeTo: .largeTitle))
                        .kerning(-1)
                        .widgetAccentable()
                        .padding(.trailing, 12)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Opens Weather")
                .layoutPriority(1)
                Link(destination: WidgetLink.weather.url) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(WeatherRules.todayPhrase(report, now: entry.date))
                            .font(.subheadline.weight(.medium))
                        Text(WeatherRules.highLow(report.today, unit: unit))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(tone(Theme.secondary, 0.75))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 48, maxHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityElement(children: .combine)
            }
            if let words = words(report, alerts: alerts, unit: unit) {
                Link(destination: WidgetLink.weather.url) {
                    Text(words)
                        .font(.footnote)
                        .foregroundStyle(tone(Theme.itemInk))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 6)
            }
            Link(destination: WidgetLink.weather.url) {
                VStack(alignment: .leading, spacing: 0) {
                    if !isStale(report), let strip = RainStrip(report, now: entry.date), !strip.isAllWet {
                        RainStripView(strip: strip, thickness: 4, showsStrength: false, labelFont: .system(size: 10), labelColor: tone(Theme.secondary, 0.75), isGlass: isGlass)
                            .padding(.top, 9)
                    }
                    if entry.showsFiveDays {
                        fiveDays(report.days, unit: unit)
                            .padding(.top, 10)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Entries are drawn up to a day ahead, so this is true only once updates have stopped coming.
    private func isStale(_ report: WeatherReport) -> Bool {
        entry.date.timeIntervalSince(report.fetchedAt) > 6 * 3_600
    }

    /// Any alert, or else what changes over the next two days. When the forecast hasn't been updated for
    /// a few hours, when it is from.
    private func words(_ report: WeatherReport, alerts: AlertLine?, unit: TemperatureUnit) -> AttributedString? {
        if isStale(report) {
            return AttributedString(WeatherRules.offlineNote(fetchedAt: report.fetchedAt, now: entry.date) + ".")
        }
        if let alerts { return AlertText.styled(alerts, linked: false) }
        return WeatherRules.changeLine(report, unit: unit).map { AttributedString($0) }
    }

    private func fiveDays(_ days: [WeatherDay], unit: TemperatureUnit) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(Array(days.prefix(5))) { day in
                VStack(alignment: .leading, spacing: 0) {
                    // Forecast days start at midnight where the place is; midday keeps the right weekday.
                    Text(day.date.addingTimeInterval(12 * 3_600), format: .dateTime.weekday(.abbreviated))
                        .font(.footnote.weight(.semibold))
                        .widgetAccentable()
                    Text(WeatherRules.shortCondition(day))
                        .accessibilityLabel(day.condition)
                        .foregroundStyle(tone(Theme.itemInk))
                    Text(WeatherRules.lowToHigh(day, unit: unit))
                        .monospacedDigit()
                        .foregroundStyle(tone(Theme.secondary, 0.75))
                }
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Calendar and To do

    private func lists(height: CGFloat) -> some View {
        // The foot of each column has its own room, so a count never costs a row.
        let lines = (height - Self.ruleGap - footerHeight - Self.margin) / line
        let events = entry.content.events
        let todos = entry.content.todos
        let inner = Self.columnGap / 2
        return HStack(alignment: .top, spacing: 0) {
            if let events {
                column(WidgetPlan.calendar(events, now: entry.date, lines: lines), section: .calendar, app: .calendar, leading: Self.margin, trailing: todos == nil ? Self.margin : inner) { eventRow($0) }
            }
            if let todos {
                let span = WidgetPlan.span(events ?? [], now: entry.date)
                column(WidgetPlan.todos(todos, now: entry.date, span: span, lines: lines), section: .todos, app: .reminders, leading: events == nil ? Self.margin : inner, trailing: Self.margin) { row in
                    (WidgetLink.todo(row.id), item(row.entry.title, time: row.time))
                }
            }
            if events == nil, todos == nil {
                Text("Turn on Calendar or To do in Decent digest’s Settings to see them here.")
                    .font(.footnote)
                    .foregroundStyle(tone(Theme.secondary, 0.75))
                    .padding(.horizontal, Self.margin)
                    .padding(.top, Self.ruleGap)
            }
        }
    }

    private var footerHeight: CGFloat { line + 4 }

    /// The rows that fit, and at the foot what doesn't. A tap on a row opens it in Decent digest, and
    /// one on the heading opens Calendar or Reminders; anywhere else in the column, blank space included,
    /// opens the section. Margins and gaps are therefore inside the links.
    private func column<Entry: Sendable & Identifiable>(_ column: WidgetColumn<Entry>, section: WidgetLink, app: WidgetLink.AppleApp, leading: CGFloat, trailing: CGFloat, row: @escaping (WidgetRow<Entry>) -> (WidgetLink, some View)) -> some View {
        func link(_ link: WidgetLink, above: CGFloat = 0, below: CGFloat = 0, _ label: some View) -> some View {
            Link(destination: link.url) {
                label
                    .padding(.top, above)
                    .padding(.bottom, below)
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
                    .contentShape(Rectangle())
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            FittingRows {
                let heading = line * WidgetPlan.headingHeight
                link(.app(app), above: Self.ruleGap, HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // The same serif as the app's section titles.
                    Text(column.title)
                        .font(.custom(Theme.serifFamily, size: 18, relativeTo: .headline))
                        .minimumScaleFactor(0.85)
                        .widgetAccentable()
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    if let aside = column.aside { small(aside) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: heading, maxHeight: heading, alignment: .topLeading))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint(app == .calendar ? "Opens Calendar" : "Opens Reminders")
                    .layoutValue(key: OneLineHeight.self, value: heading + Self.ruleGap)
                if let note = column.note {
                    link(section, quiet(note))
                        .layoutValue(key: OneLineHeight.self, value: line)
                }
                ForEach(column.rows) { one in
                    let above = line * one.above
                    let (destination, label) = row(one)
                    if let name = one.section {
                        let height = line * WidgetPlan.sectionHeight
                        link(section, above: above, groupLabel(name)
                            .frame(minHeight: height, maxHeight: height, alignment: .top))
                            .accessibilityAddTraits(.isHeader)
                            .layoutValue(key: OneLineHeight.self, value: height + above)
                        link(destination, label.padding(.leading, Self.itemIndent))
                            .layoutValue(key: OneLineHeight.self, value: line)
                    } else {
                        link(destination, above: above, label.padding(.leading, one.isUnderLabel ? Self.itemIndent : 0))
                            .layoutValue(key: OneLineHeight.self, value: line + above)
                    }
                }
            }
            // Takes the height its rows need first; the blank space below gets the rest.
            .layoutPriority(1)
            link(section, Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity))
                .accessibilityHidden(true)
            link(section, below: Self.margin, small(column.footer ?? "")
                .frame(maxWidth: .infinity, minHeight: footerHeight, maxHeight: footerHeight, alignment: .bottomLeading))
                .accessibilityHidden(column.footer == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(tone(Theme.secondary, 0.75))
            .frame(maxWidth: .infinity, minHeight: line, alignment: .leading)
    }

    /// A count or a time: smaller than the titles, in gray.
    private func small(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(tone(Theme.secondary, 0.75))
    }

    /// Between groups: the next one's name, in ink so it isn't taken for a time, then a thin line to
    /// the column's edge.
    private func groupLabel(_ name: String) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(tone(Theme.ink))
            Rectangle()
                .fill(tone(Theme.rule, 0.3))
                .frame(height: 1)
        }
    }

    private func eventRow(_ row: WidgetRow<AgendaEvent>) -> (WidgetLink, some View) {
        let isNow = CalendarAgenda.timing(of: row.entry, now: entry.date) == .now
        let label = item(row.entry.entry.title, time: row.time)
            .background { if isNow { nowMark } }
            .accessibilityValue(isNow ? "Happening now" : "")
        return (.event(row.id), label)
    }

    /// A title, on two lines when there is room, after its time in small gray.
    private func item(_ title: String, time: String?) -> some View {
        var text = Text(title)
        if let time {
            let lead = Text("\(time)\u{2002}")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(tone(Theme.secondary, 0.75))
            text = Text("\(lead)\(text)")
        }
        return text
            .font(.footnote)
            .foregroundStyle(tone(Theme.itemInk))
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: line, alignment: .leading)
            .contentShape(Rectangle())
    }

    /// Behind the event happening now: the page's pale slate, or on glass an outline.
    @ViewBuilder
    private var nowMark: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if isGlass {
                shape.strokeBorder(.white.opacity(0.7), lineWidth: 1)
            } else {
                shape.fill(Theme.nowTint)
            }
        }
        .padding(.horizontal, -7)
        .padding(.vertical, -1)
    }
}

/// A row's height when its title takes one line.
private struct OneLineHeight: LayoutValueKey {
    static let defaultValue: CGFloat = 0
}

/// Rows top to bottom, one line to a title, with any height left over going to the titles that want a
/// second line, from the top. Measured in one pass: drawing each arrangement to see which fits costs far
/// more, and iOS drops an update that takes too much.
private struct FittingRows: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: heights(width: width, space: proposal.height, subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var y = bounds.minY
        // The size settled on above, so both passes agree.
        for (subview, height) in zip(subviews, heights(width: bounds.width, space: proposal.height ?? bounds.height, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }

    private func heights(width: CGFloat, space: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        var heights = subviews.map { $0[OneLineHeight.self] }
        var room = (space ?? .infinity) - heights.reduce(0, +)
        for (index, subview) in subviews.enumerated() {
            let extra = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height - heights[index]
            if extra > 0, extra <= room {
                heights[index] += extra
                room -= extra
            }
        }
        return heights
    }
}

#Preview("Paper", as: .systemLarge) {
    DigestWidget()
} timeline: {
    DigestProvider.sample()
}

#Preview("Dark, five days", as: .systemLarge) {
    DigestWidget()
} timeline: {
    var entry = DigestProvider.sample()
    let _ = entry.background = .dark
    let _ = entry.showsFiveDays = true
    entry
}

#Preview("Evening", as: .systemLarge) {
    DigestWidget()
} timeline: {
    var entry = DigestProvider.sample()
    let _ = entry.date = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: entry.date) ?? entry.date
    entry
}
