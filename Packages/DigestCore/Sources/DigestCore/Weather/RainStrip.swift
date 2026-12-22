import Foundation

/// How hard it rains or snows in an hour.
public enum RainLevel: Int, Codable, Sendable, Comparable {
    case dry, light, moderate, heavy

    public static func < (one: RainLevel, other: RainLevel) -> Bool { one.rawValue < other.rawValue }

    /// Meteorologists' usual cutoffs: moderate rain from 2.5 mm an hour, heavy from 7.6. Snow is measured
    /// as the water in it, about a tenth of its depth, so its cutoffs are half an inch and an inch of snow.
    public init(sky: Sky, millimeters: Double?) {
        guard sky.isWet else { self = .dry; return }
        let amount = millimeters ?? 0
        let (moderate, heavy) = sky == .snow ? (1.3, 2.5) : (2.5, 7.6)
        self = amount > heavy ? .heavy : amount > moderate ? .moderate : .light
    }
}

/// The hours ahead as one thin strip, shaded where rain, snow or storms are expected.
public struct RainStrip: Sendable, Equatable {
    public struct Hour: Sendable, Equatable {
        public var date: Date
        public var level: RainLevel
        /// "Now", then every few hours "2p".
        public var label: String?
    }

    public var hours: [Hour]

    /// True when every hour is wet, so without the shading the strip says nothing the words don't.
    public var isAllWet: Bool { hours.allSatisfy { $0.level > .dry } }

    static let usualHours = 12
    static let mostHoursToShowTheEnd = 18

    /// The next 12 hours, or through midnight when today's rain starts later than that, and a few more
    /// when that shows it stopping. Nil when it stays dry.
    public init?(_ report: WeatherReport, now: Date, calendar: Calendar = .current, locale: Locale = .current) {
        let thisHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let ahead = report.hours.filter { $0.date >= thisHour }
        guard !ahead.isEmpty else { return nil }
        var levels = ahead.map { RainLevel(sky: $0.sky, millimeters: $0.precipitation) }
        // It can be raining now in an hour forecast as dry.
        if report.sky.isWet { levels[0] = max(levels[0], .light) }
        guard let first = levels.firstIndex(where: { $0 > .dry }) else { return nil }
        var count = min(Self.usualHours, ahead.count)
        if first >= count {
            guard calendar.isDate(ahead[first].date, inSameDayAs: now) else { return nil }
            count = ahead.prefix { calendar.isDate($0.date, inSameDayAs: now) }.count
        }
        if let stop = levels[first...].firstIndex(of: .dry), stop < Self.mostHoursToShowTheEnd {
            count = max(count, stop + 1)
        }
        let step = max(3, Int((Double(count) / 4).rounded(.up)))
        hours = (0..<count).map { index in
            // The last cells have no room for a label.
            let hasLabel = index.isMultiple(of: step) && (index == 0 || index <= count - 2)
            let label = index == 0 ? "Now" : WeatherRules.hourMark(ahead[index].date, calendar: calendar, locale: locale)
            return Hour(date: ahead[index].date, level: levels[index], label: hasLabel ? label : nil)
        }
    }
}
