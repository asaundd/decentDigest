import Foundation

/// Where a tap on a widget goes: a section of Decent digest, with the tapped item open, or another app.
/// iOS always hands a widget's links to the widget's own app, so Decent digest passes the last kind on.
public enum WidgetLink: Hashable, Sendable {
    /// The weather, with the week open.
    case weather
    case calendar
    case todos
    /// One event, by its row's id (`AgendaEvent.id`).
    case event(String)
    /// One to-do, by its identifier.
    case todo(String)
    /// One of Apple's own apps.
    case app(AppleApp)

    public enum AppleApp: String, CaseIterable, Sendable {
        case calendar, reminders, weather

        /// The section that stands in when the app can't be opened.
        public var section: WidgetLink {
            switch self {
            case .calendar: .calendar
            case .reminders: .todos
            case .weather: .weather
            }
        }
    }

    private static let scheme = "decentdigest"
    private static let host = "widget"

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = Self.host
        switch self {
        case .weather: parts.path = "/weather"
        case .calendar: parts.path = "/calendar"
        case .todos: parts.path = "/todos"
        case .event(let id):
            parts.path = "/event"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        case .todo(let id):
            parts.path = "/todo"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        case .app(let app):
            parts.path = "/app"
            parts.queryItems = [URLQueryItem(name: "id", value: app.rawValue)]
        }
        return parts.url ?? URL(string: "\(Self.scheme)://\(Self.host)")!
    }

    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == Self.scheme, parts.host == Self.host else { return nil }
        let id = parts.queryItems?.first { $0.name == "id" }?.value
        switch parts.path {
        case "/weather": self = .weather
        case "/calendar": self = .calendar
        case "/todos": self = .todos
        case "/event":
            guard let id, !id.isEmpty else { return nil }
            self = .event(id)
        case "/todo":
            guard let id, !id.isEmpty else { return nil }
            self = .todo(id)
        case "/app":
            guard let app = id.flatMap({ AppleApp(rawValue: $0) }) else { return nil }
            self = .app(app)
        default:
            return nil
        }
    }
}
