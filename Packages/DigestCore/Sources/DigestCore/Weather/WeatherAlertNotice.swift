import Foundation

/// A weather alert as its agency issued it. The name is never reworded, the agency is always named,
/// and a tap opens Apple's page about it, as Apple asks of apps that show its alerts.
public struct WeatherAlertNotice: Codable, Sendable, Hashable {
    /// e.g. "Flood Watch".
    public var name: String
    /// e.g. "National Weather Service".
    public var agency: String
    public var page: URL
    /// Higher is worse; 0 when the agency doesn't say.
    public var severity: Int

    public init(name: String, agency: String, page: URL, severity: Int) {
        self.name = name
        self.agency = agency
        self.page = page
        self.severity = severity
    }
}

/// The words before the forecast when alerts are in effect: "Flood Watch (National Weather Service)."
public struct AlertLine: Sendable, Equatable {
    /// The worst alert, and a second one from the same agency.
    public var named: [WeatherAlertNotice]
    /// Alerts beyond the ones named.
    public var more: Int

    public var agency: String { named.first?.agency ?? "" }
    /// What goes between two names.
    public var joiner: String { more > 0 ? ", " : " and " }
    /// What follows the names: " (National Weather Service)."
    public var ending: String {
        let rest = more == 0 ? "" : named.count > 1 ? ", and \(more) more" : " and \(more) more"
        return "\(rest) (\(agency))."
    }

    public var text: String { named.map(\.name).joined(separator: joiner) + ending }
}

extension WeatherReport {
    /// Alerts come without an end time, so one from an old forecast is dropped rather than left up
    /// after it may be over.
    static let alertLife: TimeInterval = 4 * 3_600

    /// The alerts to show, worst first. Nil when there are none.
    public func alertLine(now: Date) -> AlertLine? {
        guard let alerts, now.timeIntervalSince(fetchedAt) < Self.alertLife else { return nil }
        // Agencies issue the same alert once per area; it is named once.
        var seen: Set<String> = []
        let distinct = alerts.filter { !$0.name.isEmpty && seen.insert($0.name).inserted }
        // Alerts equally severe keep the order they came in.
        let ranked = distinct.enumerated()
            .sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }
            .map(\.element)
        guard let worst = ranked.first else { return nil }
        let named = [worst] + ranked.dropFirst().filter { $0.agency == worst.agency }.prefix(1)
        return AlertLine(named: named, more: ranked.count - named.count)
    }
}
