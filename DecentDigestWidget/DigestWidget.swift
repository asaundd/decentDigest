import AppIntents
import DigestCore
import SwiftUI
import WidgetKit

@main
struct DecentDigestWidgets: WidgetBundle {
    var body: some Widget {
        DigestWidget()
        LockTemperatureWidget()
        LockHighLowWidget()
        LockConditionsWidget()
    }
}

/// The large Home Screen widget: weather across the top, Calendar and To do side by side below it.
struct DigestWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DigestWidget", intent: DigestWidgetOptions.self, provider: DigestProvider()) { entry in
            DigestWidgetView(entry: entry)
        }
        .configurationDisplayName("Your day")
        .description("Weather, calendar, and to-dos.")
        .supportedFamilies([.systemLarge])
        // The view sets its own margins, so more fits.
        .contentMarginsDisabled()
    }
}

// MARK: Edit Widget

/// The choices under Edit Widget. The clear and tinted looks aren't here: iOS sets those for the whole
/// Home Screen, and the widget follows.
struct DigestWidgetOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Your day"
    static let description = IntentDescription("Choose how the widget looks.")

    @Parameter(title: "Background", default: .automatic)
    var background: WidgetBackground

    @Parameter(title: "Five-day forecast", default: false)
    var showsFiveDays: Bool
}

enum WidgetBackground: String, AppEnum {
    /// Paper in light mode and dark in dark mode.
    case automatic
    case paper
    case dark

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Background"
    static let caseDisplayRepresentations: [WidgetBackground: DisplayRepresentation] = [
        .automatic: "Automatic",
        .paper: "Paper",
        .dark: "Dark",
    ]
}

// MARK: Timeline

struct DigestEntry: TimelineEntry {
    var date: Date
    var content: WidgetContent
    var background: WidgetBackground = .automatic
    var showsFiveDays = false
}

/// What one update read. Kept only for the update being drawn.
struct WidgetContent: Sendable {
    var isSetUp = true
    var showsWeather = true
    /// Nil when the section is off or its access is declined.
    var events: [CalendarEntry]?
    var todos: [TodoEntry]?
    var report: WeatherReport?
}

struct DigestProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DigestEntry {
        Self.sample()
    }

    func snapshot(for options: DigestWidgetOptions, in context: Context) async -> DigestEntry {
        // The widget gallery shows sample content until the app is set up.
        let isPreview = context.isPreview
        let now = Date.now
        let content = await WidgetContent.load(now: now)
        if isPreview, !content.isSetUp { return Self.sample() }
        return DigestEntry(date: now, content: content, background: options.background, showsFiveDays: options.showsFiveDays)
    }

    func timeline(for options: DigestWidgetOptions, in context: Context) async -> Timeline<DigestEntry> {
        let now = Date.now
        let content = await WidgetContent.load(now: now)
        let moments = WidgetTimeline.moments(now: now, events: content.events ?? [], hasWeather: content.report != nil)
        let entries = moments.map {
            DigestEntry(date: $0, content: content, background: options.background, showsFiveDays: options.showsFiveDays)
        }
        return Timeline(entries: entries, policy: .after(WidgetTimeline.nextRefresh(now: now, report: content.report, hasLists: content.events != nil || content.todos != nil)))
    }

    /// The app's sample day, at 9:41 in the morning so it is full.
    static func sample() -> DigestEntry {
        let morning = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: .now) ?? .now
        let digest = SampleDigest.make(now: morning)
        return DigestEntry(date: morning, content: WidgetContent(events: digest.events, todos: digest.todos, report: digest.weather))
    }
}

extension WidgetContent {
    /// Reads Calendar and Reminders live, as the app does, and uses the last forecast or fetches a new one.
    @MainActor
    static func load(now: Date) async -> WidgetContent {
        guard let shared = UserDefaults(suiteName: SharedSettings.appGroup) else { return WidgetContent(isSetUp: false) }
        let settings = WidgetSettings(shared: shared)
        guard settings.isSetUp else { return WidgetContent(isSetUp: false) }

        var content = WidgetContent(showsWeather: settings.showsWeather)
        let source = EventKitSource()
        if settings.showsCalendar, source.calendarAccess() == .granted {
            content.events = source.events(in: CalendarAgenda.fetchRange(now: now))
                .filter { !settings.excludedCalendarIDs.contains($0.calendarID) }
        }
        if settings.showsTodos, source.remindersAccess() == .granted {
            content.todos = await source.incompleteReminders()
                .filter { !settings.excludedListIDs.contains($0.listID) }
        }
        if settings.showsWeather { content.report = await WidgetForecasts.current(settings, shared: shared, now: now) }
        return content
    }
}

/// The forecast every widget shares. iOS often updates them together, so one fetch serves them all.
@MainActor
enum WidgetForecasts {
    private static var fetching: (place: WeatherPlace, started: Date, task: Task<WeatherReport?, Never>)?

    /// The last forecast while it is fresh, or a new one. When the fetch fails or is slow, the last one
    /// stands: iOS gives an update only so long, and one that never comes leaves the widget blank.
    static func current(_ settings: WidgetSettings, shared: UserDefaults, now: Date) async -> WeatherReport? {
        guard let place = settings.place else { return nil }
        if let report = settings.report, now.timeIntervalSince(report.fetchedAt) < WidgetTimeline.forecastReuse(report, now: now) { return report }
        let task: Task<WeatherReport?, Never>
        // A fetch that never came back is given up on, so it can't hold every later update to the old forecast.
        if let fetching, fetching.place == place, now.timeIntervalSince(fetching.started) < WidgetTimeline.fetchLimit {
            task = fetching.task
        } else {
            task = Task {
                let fresh = try? await WeatherKitSource().report(latitude: place.latitude, longitude: place.longitude, now: now)
                // Kept even when it comes too late for this update, for the next one.
                if let fresh { SharedSettings.keep(fresh, for: place, in: shared) }
                if fetching?.started == now { fetching = nil }
                return fresh
            }
            fetching = (place, now, task)
        }
        return await first(of: task, within: WidgetTimeline.forecastWait) ?? settings.report
    }

    /// The task's value, or nil once the wait is over. The task goes on.
    private static func first(of task: Task<WeatherReport?, Never>, within wait: Duration) async -> WeatherReport? {
        let (results, continuation) = AsyncStream<WeatherReport?>.makeStream()
        Task { continuation.yield(await task.value) }
        let timer = Task {
            try? await Task.sleep(for: wait)
            continuation.yield(nil)
        }
        defer { timer.cancel() }
        for await result in results { return result }
        return nil
    }
}
