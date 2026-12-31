import Foundation

/// When the widget redraws, and when it asks iOS to read everything again. iOS draws each moment
/// ahead of time, so the event happening now and the temperature change on time without a refresh.
public enum WidgetTimeline {
    /// How far ahead moments are drawn.
    static let horizon: TimeInterval = 24 * 3_600
    /// The hours ahead whose temperature is drawn. Updates come about hourly, so later ones are spare.
    static let hoursAhead = 8
    /// Every moment is a whole widget for iOS to draw in one go, within tight limits on memory and time;
    /// past them it keeps the old picture, or gray bars on a new widget.
    static let mostMoments = 24
    /// How long an update waits for a new forecast before it draws the last one.
    public static let forecastWait: Duration = .seconds(4)
    /// How long updates share one fetch before it counts as stuck and a new one starts.
    public static let fetchLimit: TimeInterval = 60

    /// A forecast younger than this is used as it is: under an hour, or under half an hour with rain,
    /// snow or storms here or close. Forecasts count toward WeatherKit's quota.
    public static func forecastReuse(_ report: WeatherReport, now: Date) -> TimeInterval {
        (isWetSoon(report, now: now) ? 25 : 50) * 60
    }

    private static func isWetSoon(_ report: WeatherReport, now: Date) -> Bool {
        let soon = now.addingTimeInterval(3 * 3_600)
        return report.sky.isWet || report.hours.contains { $0.sky.isWet && $0.date > now.addingTimeInterval(-3_600) && $0.date < soon }
    }

    /// Now, then each time something on the widget changes: an event starts or ends, a new hour of
    /// the forecast, a new day. Midnight is always among them, since the widget shows the date.
    public static func moments(now: Date, events: [CalendarEntry], hasWeather: Bool, calendar: Calendar = .current) -> [Date] {
        let end = now.addingTimeInterval(horizon)
        var times = events.filter { !$0.isAllDay }.flatMap { [$0.start, $0.end] }
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        if let midnight { times.append(midnight) }
        if hasWeather, let hour = calendar.dateInterval(of: .hour, for: now)?.end {
            times += (0..<hoursAhead).map { hour.addingTimeInterval(Double($0) * 3_600) }
        }
        let ahead = Set(times.filter { $0 > now && $0 < end }).sorted()
        guard ahead.count > mostMoments - 1 else { return [now] + ahead }
        let kept = ahead.prefix(mostMoments - 1)
        if let midnight, !kept.contains(midnight) { return [now] + kept.dropLast() + [midnight] }
        return [now] + kept
    }

    /// Every half hour when the widget shows events or to-dos, since iOS doesn't tell it when they change
    /// in Calendar or Reminders; otherwise hourly, or every half hour when rain, snow or storms are here
    /// or close or the forecast is old. Every three hours overnight, unless it is wet. iOS allows only so
    /// many refreshes a day.
    public static func nextRefresh(now: Date, report: WeatherReport?, hasLists: Bool = false, calendar: Calendar = .current) -> Date {
        // The new forecast didn't come in time, so try again sooner.
        let isOld = report.map { now.timeIntervalSince($0.fetchedAt) >= forecastReuse($0, now: now) } ?? false
        if isOld || report.map({ isWetSoon($0, now: now) }) == true { return now.addingTimeInterval(30 * 60) }
        let hour = calendar.component(.hour, from: now)
        if hour >= 23 || hour < 4 { return now.addingTimeInterval(3 * 3_600) }
        return now.addingTimeInterval(hasLists ? 30 * 60 : 3_600)
    }
}
