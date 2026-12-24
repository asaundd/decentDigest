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
    @ScaledMetric(relativeTo: .footnote) private var row: CGFloat = 20
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 46

    private static let margin: CGFloat = 20
    /// How far items sit in from their day or group's name.
    private static let indent: CGFloat = 6
    /// How far the To do panel reaches past its text.
    private static let panelInset: CGFloat = 9

    /// Clear or tinted: iOS drops every color and keeps only how see-through each part is.
    private var isGlass: Bool { renderingMode != .fullColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if entry.content.isSetUp {
                top
                Rectangle()
                    .fill(tone(Theme.ink))
                    .frame(width: 40, height: 1)
                    .padding(.vertical, 12)
                    .accessibilityHidden(true)
                GeometryReader { space in
                    lists(rows: space.size.height / row)
                }
            } else {
                Text("Open Decent digest to fill in this widget.")
                    .font(.subheadline)
                    .foregroundStyle(tone(Theme.secondary, 0.75))
            }
        }
        .foregroundStyle(tone(Theme.ink))
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                Text(entry.date, format: .dateTime.month(.wide).day())
                    .font(.footnote)
                    .foregroundStyle(tone(Theme.secondary, 0.75))
            }
        }
    }

    private func weather(_ report: WeatherReport, unit: TemperatureUnit) -> some View {
        let alerts = report.alertLine(now: entry.date)
        return VStack(alignment: .leading, spacing: 0) {
            Link(destination: WidgetLink.weather.url) {
                HStack(alignment: .center, spacing: 12) {
                    Text(unit.degrees(report.temperature))
                        .font(.custom(Theme.serifFamily, size: 48, relativeTo: .largeTitle))
                        .kerning(-1)
                        .widgetAccentable()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(WeatherRules.todayPhrase(report, now: entry.date))
                            .font(.callout.weight(.medium))
                        Text(WeatherRules.highLow(report.today, unit: unit))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(tone(Theme.secondary, 0.75))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .frame(height: 48)
            }
            .accessibilityElement(children: .combine)
            if let line = line(report, alerts: alerts, unit: unit) {
                // With an alert, a tap goes to Apple's page about it.
                Link(destination: WidgetLink.weather(alert: alerts?.named.first?.page).url) {
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(tone(Theme.itemInk))
                        .lineLimit(alerts == nil ? 2 : 3)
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

    /// Any alert, then what changes over the next two days. When the forecast hasn't been updated for
    /// a few hours, when it is from.
    private func line(_ report: WeatherReport, alerts: AlertLine?, unit: TemperatureUnit) -> AttributedString? {
        if isStale(report) {
            return AttributedString(WeatherRules.offlineNote(fetchedAt: report.fetchedAt, now: entry.date) + ".")
        }
        let change = WeatherRules.changeLine(report, unit: unit)
        guard let alerts else { return change.map { AttributedString($0) } }
        return AlertText.styled(alerts, linked: false) + AttributedString(change.map { " " + $0 } ?? "")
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

    private func lists(rows: Double) -> some View {
        HStack(alignment: .top, spacing: 11 + Self.panelInset) {
            if let events = entry.content.events {
                column(WidgetPlan.calendar(events, now: entry.date, rows: rows)) { eventRow($0) }
            }
            if let todos = entry.content.todos {
                column(WidgetPlan.todos(todos, now: entry.date, rows: rows), onPanel: true) { todoRow($0) }
            }
            if entry.content.events == nil, entry.content.todos == nil {
                Text("Turn on Calendar or To do in Decent digest’s Settings to see them here.")
                    .font(.footnote)
                    .foregroundStyle(tone(Theme.secondary, 0.75))
            }
        }
    }

    /// The rows that fit, one line each. Room left under them goes to titles too long for one line,
    /// from the top, so none is cut short beside empty space.
    private func column<Item: Sendable & Identifiable>(_ groups: [WidgetGroup<Item>], onPanel: Bool = false, @ViewBuilder item: @escaping (Item) -> some View) -> some View {
        FittingRows(row: row) {
            rows(groups, item: item)
        }
        .lineLimit(1)
        .background { if onPanel { panel } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Behind the to-dos, ending where they end, so a short list leaves open page rather than an empty box.
    private var panel: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(tone(Theme.widgetPanel, 0.12))
            .padding(.leading, -Self.panelInset)
            .padding(.trailing, -(Self.panelInset - 2))
            .padding(.vertical, -6)
    }

    @ViewBuilder
    private func rows<Item: Sendable & Identifiable>(_ groups: [WidgetGroup<Item>], @ViewBuilder item: @escaping (Item) -> some View) -> some View {
        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(group.title)
                    .font(.footnote.weight(.semibold))
                    .widgetAccentable()
                    .accessibilityAddTraits(.isHeader)
                if group.more > 0, group.saysMoreBesideTitle {
                    quiet("\(group.more) more")
                }
            }
            .frame(height: row)
            .padding(.top, index == 0 ? 0 : row * WidgetPlan.gap)
            ForEach(group.items) { one in
                item(one)
                    .padding(.leading, Self.indent)
            }
            if let note = group.note {
                quiet(note)
                    .padding(.leading, Self.indent)
            }
            if group.more > 0, !group.saysMoreBesideTitle {
                quiet("\(group.more) more")
                    .padding(.leading, Self.indent)
            }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(tone(Theme.secondary, 0.75))
            .frame(height: row)
    }

    private func eventRow(_ event: AgendaEvent) -> some View {
        let isNow = CalendarAgenda.timing(of: event, now: entry.date) == .now
        return Link(destination: WidgetLink.event(event.entry.start).url) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(AgendaFormat.timeColumn(event.label))
                    .font(.caption)
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(tone(Theme.secondary, 0.75))
                    .frame(width: timeWidth, alignment: .leading)
                Text(event.entry.title)
                    .font(.footnote)
                    .lineLimit(2)
                    .foregroundStyle(tone(Theme.itemInk))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 1)
            .frame(minHeight: row)
            .background { if isNow { nowMark } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isNow ? "Happening now" : "")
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
        .padding(.horizontal, -5)
    }

    private func todoRow(_ todo: TodoEntry) -> some View {
        Link(destination: WidgetLink.todo(todo.id).url) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(todo.title)
                    .font(.footnote)
                    .lineLimit(2)
                    .foregroundStyle(tone(Theme.itemInk))
                Spacer(minLength: 0)
                if let note = TodoRules.note(for: todo, now: entry.date) {
                    Text(note)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(tone(Theme.secondary, 0.75))
                        .layoutPriority(1)
                }
            }
            .padding(.vertical, 1)
            .frame(minHeight: row)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rows top to bottom, one line each, with any height left over going to the ones that want a second
/// line, from the top. Measured in one pass: drawing each arrangement to see which fits costs far more,
/// and iOS drops an update that takes too much.
private struct FittingRows: Layout {
    /// The height of a one-line row.
    var row: CGFloat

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
        var heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: row)).height }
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
