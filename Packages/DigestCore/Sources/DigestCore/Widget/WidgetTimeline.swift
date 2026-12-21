import Foundation

/// When the widget redraws, and when it asks iOS to read everything again. iOS draws each moment
/// ahead of time, so the event happening now and the temperature change on time without a refresh.
public enum WidgetTimeline {
    /// How far ahead moments are drawn.
    static let horizon: TimeInterval = 24 * 3_600
    static let mostMoments = 60
    /// A forecast younger than this is used as it is.
    public static let forecastReuse: TimeInterval = 25 * 60

    /// Now, then each time something on the widget changes: an event starts or ends, a new hour of
    /// the forecast, a new day.
    public static func moments(now: Date, events: [CalendarEntry], hasWeather: Bool, calendar: Calendar = .current) -> [Date] {
        let end = now.addingTimeInterval(horizon)
        var times = events.filter { !$0.isAllDay }.flatMap { [$0.start, $0.end] }
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            times.append(midnight)
        }
        if hasWeather, let hour = calendar.dateInterval(of: .hour, for: now)?.end {
            times += (0..<24).map { hour.addingTimeInterval(Double($0) * 3_600) }
        }
        let ahead = Set(times.filter { $0 > now && $0 < end }).sorted()
        return [now] + ahead.prefix(mostMoments - 1)
    }

    /// Hourly, twice as often when rain, snow or storms are here or close, and every three hours
    /// overnight. iOS allows only so many refreshes a day, and forecasts count toward WeatherKit's quota.
    public static func nextRefresh(now: Date, report: WeatherReport?, calendar: Calendar = .current) -> Date {
        let soon = now.addingTimeInterval(3 * 3_600)
        let wetSoon = report.map { report in
            report.sky.isWet || report.hours.contains { $0.sky.isWet && $0.date > now.addingTimeInterval(-3_600) && $0.date < soon }
        } ?? false
        if wetSoon { return now.addingTimeInterval(30 * 60) }
        let hour = calendar.component(.hour, from: now)
        return now.addingTimeInterval(hour >= 23 || hour < 4 ? 3 * 3_600 : 3_600)
    }
}
