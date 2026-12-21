import Foundation

/// What the app hands its widget: the reader's choices and the last forecast, copied into the app
/// group's defaults. The app's own defaults stay the source of truth. Events and to-dos are never
/// copied; the widget reads them live from Calendar and Reminders, as the app does.
public enum SharedSettings {
    public static let appGroup = "group.com.decentdigest.app"

    private static let choiceKeys = [
        DigestPreferences.Keys.finishedSetup,
        DigestPreferences.Keys.hiddenSections,
        AgendaModel.Keys.excludedCalendars,
        AgendaModel.Keys.excludedLists,
    ]
    private static let weatherKeys = [
        WeatherModel.Keys.typedCity,
        WeatherModel.Keys.place,
        WeatherModel.Keys.report,
    ]
    static let widgetForecastKey = "widget.forecast"

    /// Copies the reader's choices for the widget.
    /// - Parameter hasPlace: false once location is off and no city is typed, so the widget forgets the place.
    public static func publish(from defaults: UserDefaults = .standard, to shared: UserDefaults, hasPlace: Bool) {
        for key in choiceKeys + weatherKeys {
            let isWeather = weatherKeys.contains(key)
            if let value = defaults.object(forKey: key), hasPlace || !isWeather {
                shared.set(value, forKey: key)
            } else {
                shared.removeObject(forKey: key)
            }
        }
        if !hasPlace { shared.removeObject(forKey: widgetForecastKey) }
    }

    /// Keeps a forecast the widget fetched on its own, for its next update.
    public static func keep(_ report: WeatherReport, for place: WeatherPlace, in shared: UserDefaults) {
        if let data = try? JSONEncoder().encode(WidgetForecast(place: place, report: report)) {
            shared.set(data, forKey: widgetForecastKey)
        }
    }
}

struct WidgetForecast: Codable {
    var place: WeatherPlace
    var report: WeatherReport
}

/// The reader's choices as the widget sees them.
public struct WidgetSettings: Sendable, Equatable {
    /// False until the app has been set up and opened once with this version.
    public var isSetUp: Bool
    public var showsWeather: Bool
    public var showsCalendar: Bool
    public var showsTodos: Bool
    public var excludedCalendarIDs: Set<String>
    public var excludedListIDs: Set<String>
    /// The typed city, or where the device was when the app was last open.
    public var place: WeatherPlace?
    /// The newest forecast for that place, from the app or the widget itself.
    public var report: WeatherReport?

    public init(shared: UserDefaults) {
        let hidden = Set(shared.stringArray(forKey: DigestPreferences.Keys.hiddenSections) ?? [])
        func shows(_ section: DigestPreferences.Section) -> Bool { !hidden.contains(section.rawValue) }
        func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            shared.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        isSetUp = shared.bool(forKey: DigestPreferences.Keys.finishedSetup)
        showsWeather = shows(.weather)
        showsCalendar = shows(.calendar)
        showsTodos = shows(.todos)
        excludedCalendarIDs = Set(shared.stringArray(forKey: AgendaModel.Keys.excludedCalendars) ?? [])
        excludedListIDs = Set(shared.stringArray(forKey: AgendaModel.Keys.excludedLists) ?? [])

        let appPlace = decode(WeatherPlace.self, WeatherModel.Keys.place)
        let target = decode(WeatherPlace.self, WeatherModel.Keys.typedCity) ?? appPlace
        place = target
        // The app saves a forecast with the place it is for; one for another place is no use.
        let fromApp = appPlace == target ? decode(WeatherReport.self, WeatherModel.Keys.report) : nil
        let own = decode(WidgetForecast.self, SharedSettings.widgetForecastKey)
        let fromWidget = own?.place == target ? own?.report : nil
        report = [fromApp, fromWidget].compactMap { $0 }.max { $0.fetchedAt < $1.fetchedAt }
    }
}
