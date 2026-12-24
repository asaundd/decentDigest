import Foundation

/// What the Lock Screen's rectangular widget says, in up to three short lines and no temperatures:
/// an alert first, then the rain or snow to come, then what changes tomorrow.
public struct LockConditions: Sendable, Equatable {
    /// Bold.
    public var title: String
    /// The agency behind an alert, on its own line.
    public var agency: String?
    public var detail: String?
    public var alertPage: URL?

    public init(_ report: WeatherReport, now: Date, unit: TemperatureUnit, calendar: Calendar = .current, locale: Locale = .current) {
        let phrase = WeatherRules.overnightPhrase(report, now: now, calendar: calendar, locale: locale)
            ?? WeatherRules.todayPhrase(report, now: now, calendar: calendar, locale: locale)
        if let alert = report.alertLine(now: now), let worst = alert.named.first {
            let others = alert.named.count - 1 + alert.more
            title = others > 0 ? "\(worst.name) +\(others)" : worst.name
            agency = worst.agency
            detail = phrase
            alertPage = worst.page
        } else {
            title = phrase
            detail = WeatherRules.changeLine(report, unit: unit, calendar: calendar, locale: locale)
        }
    }
}
