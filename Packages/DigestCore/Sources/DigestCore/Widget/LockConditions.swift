import Foundation

/// What the Lock Screen's rectangular widget says, in up to three short lines and no temperatures:
/// the rain or snow to come, then what changes tomorrow.
public struct LockConditions: Sendable, Equatable {
    /// Bold.
    public var title: String
    public var detail: String?

    public init(_ report: WeatherReport, now: Date, unit: TemperatureUnit, calendar: Calendar = .current, locale: Locale = .current) {
        title = WeatherRules.overnightPhrase(report, now: now, calendar: calendar, locale: locale)
            ?? WeatherRules.todayPhrase(report, now: now, calendar: calendar, locale: locale)
        detail = WeatherRules.changeLine(report, unit: unit, calendar: calendar, locale: locale)
    }
}
