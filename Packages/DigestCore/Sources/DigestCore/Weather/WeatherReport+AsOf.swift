import Foundation

extension WeatherReport {
    /// The same forecast read at a later time, so the widget stays right between fetches: the hour's
    /// own temperature and sky once a new hour starts, and tomorrow as today after midnight.
    /// Nil when the forecast doesn't reach that far.
    public func asOf(_ date: Date, calendar: Calendar = .current) -> WeatherReport? {
        let all = [today] + days
        // Forecast days start at midnight where the place is; midday keeps the right day.
        guard let index = all.firstIndex(where: { calendar.isDate($0.date.addingTimeInterval(12 * 3_600), inSameDayAs: date) }) else { return nil }
        var report = self
        report.today = all[index]
        report.days = Array(all[(index + 1)...])

        let hour = hours.last { $0.date <= date && date.timeIntervalSince($0.date) < 3_600 }
        if let hour, hour.date > fetchedAt, let degrees = hour.temperature {
            report.temperature = degrees
            report.sky = hour.sky
            report.condition = hour.condition ?? condition
        } else if index > 0 {
            // A new day with no hour to go by: yesterday's temperature would be wrong.
            return nil
        }
        return report
    }
}
