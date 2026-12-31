import DigestCore
import SwiftUI
import WidgetKit

// The Lock Screen's weather, in three small widgets that fit side by side: the temperature now, the
// high and low, and what to know about the day in words.

struct LockTemperatureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LockTemperature", provider: LockProvider()) { entry in
            LockTemperatureView(entry: entry).lockWidget(shape: Circle())
        }
        .configurationDisplayName("Temperature")
        .description("The temperature now.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct LockHighLowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LockHighLow", provider: LockProvider()) { entry in
            LockHighLowView(entry: entry).lockWidget(shape: Circle())
        }
        .configurationDisplayName("High and low")
        .description("Today’s high over its low.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct LockConditionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LockConditions", provider: LockProvider()) { entry in
            LockConditionsView(entry: entry, words: words(entry))
                .lockWidget(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), isWide: true)
        }
        .configurationDisplayName("Conditions")
        .description("When rain starts and stops, and what changes tomorrow.")
        .supportedFamilies([.accessoryRectangular])
        // The view keeps only the margin above and below, so the plate is as wide as iOS allows and still
        // as tall as the circles beside it.
        .contentMarginsDisabled()
    }

    private func words(_ entry: LockEntry) -> LockConditions? {
        entry.current.map { LockConditions($0, now: entry.date, unit: .current()) }
    }
}

// MARK: Timeline

struct LockEntry: TimelineEntry {
    var date: Date
    var isSetUp = true
    var report: WeatherReport?

    /// The forecast as it stands at this entry's time.
    var current: WeatherReport? { report?.asOf(date) }
}

struct LockProvider: TimelineProvider {
    func placeholder(in context: Context) -> LockEntry { Self.sample() }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (LockEntry) -> Void) {
        let isPreview = context.isPreview
        Task {
            let entry = await Self.load(now: .now)
            completion(isPreview && entry.report == nil ? Self.sample() : entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<LockEntry>) -> Void) {
        Task {
            let now = Date.now
            let entry = await Self.load(now: now)
            let entries = WidgetTimeline.moments(now: now, events: [], hasWeather: entry.report != nil).map {
                LockEntry(date: $0, isSetUp: entry.isSetUp, report: entry.report)
            }
            completion(Timeline(entries: entries, policy: .after(WidgetTimeline.nextRefresh(now: now, report: entry.report))))
        }
    }

    @MainActor
    private static func load(now: Date) async -> LockEntry {
        guard let shared = UserDefaults(suiteName: SharedSettings.appGroup) else { return LockEntry(date: now, isSetUp: false) }
        let settings = WidgetSettings(shared: shared)
        guard settings.isSetUp else { return LockEntry(date: now, isSetUp: false) }
        // Turned off on the digest, weather still shows here: adding the widget asks for it.
        return LockEntry(date: now, report: await WidgetForecasts.current(settings, shared: shared, now: now))
    }

    static func sample() -> LockEntry {
        let morning = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: .now) ?? .now
        return LockEntry(date: morning, report: SampleDigest.weather(now: morning))
    }
}

// MARK: Views

private struct LockTemperatureView: View {
    var entry: LockEntry

    var body: some View {
        if let report = entry.current {
            Text(TemperatureUnit.current().degrees(report.temperature))
                .font(.system(size: 28, weight: .semibold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                // The degree sign hangs to the right, so the number itself sits at the center.
                .padding(.leading, 5)
                .padding(.horizontal, 6)
        } else {
            LockNothing()
        }
    }
}

private struct LockHighLowView: View {
    var entry: LockEntry

    var body: some View {
        if let report = entry.current {
            let unit = TemperatureUnit.current()
            VStack(spacing: 2) {
                Text(unit.degrees(report.today.high))
                    .fontWeight(.semibold)
                    .padding(.leading, 4)
                Rectangle()
                    .fill(.white.opacity(0.5))
                    .frame(width: 22, height: 1)
                Text(unit.degrees(report.today.low))
                    .fontWeight(.medium)
                    .padding(.leading, 4)
            }
            .font(.system(size: 19))
            .minimumScaleFactor(0.7)
            .lineLimit(1)
            .accessibilityElement()
            .accessibilityLabel("High \(unit.degrees(report.today.high)), low \(unit.degrees(report.today.low))")
        } else {
            LockNothing()
        }
    }
}

private struct LockConditionsView: View {
    var entry: LockEntry
    var words: LockConditions?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let words {
                Text(words.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let detail = words.detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            } else {
                Text(entry.isSetUp ? "No forecast yet." : "Open Decent digest to see the weather.")
                    .font(.system(size: 13))
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct LockNothing: View {
    var body: some View {
        Text("–")
            .font(.system(size: 28, weight: .semibold))
            .accessibilityLabel("No forecast yet")
    }
}

private extension View {
    /// Light words on a black plate. The Lock Screen turns the plate into a dark blur of the photo behind
    /// it, so the words stay readable on a pale or busy one.
    func lockWidget(shape: some Shape, isWide: Bool = false) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background { shape.fill(.black) }
            .modifier(MarginAboveAndBelow(isOn: isWide))
            .widgetURL(WidgetLink.weather.url)
            .containerBackground(.clear, for: .widget)
    }
}

/// Puts back the top and bottom of the margin iOS would have set around the widget.
private struct MarginAboveAndBelow: ViewModifier {
    var isOn: Bool
    @Environment(\.widgetContentMargins) private var margins

    func body(content: Content) -> some View {
        content
            .padding(.top, isOn ? margins.top : 0)
            .padding(.bottom, isOn ? margins.bottom : 0)
    }
}

#Preview("Conditions", as: .accessoryRectangular) {
    LockConditionsWidget()
} timeline: {
    LockProvider.sample()
}
