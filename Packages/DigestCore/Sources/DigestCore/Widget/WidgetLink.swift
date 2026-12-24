import Foundation

/// Where a tap on the widget goes. iOS always opens a widget's own app first, so the app gets this
/// address and passes the reader straight on to Calendar, Reminders or Weather.
public enum WidgetLink: Equatable, Sendable {
    /// Calendar, at the event's day and time.
    case event(Date)
    /// One to-do in Reminders, by its identifier.
    case todo(String)
    case weather
    /// Apple's page about a weather alert.
    case alert(URL)

    /// Apple's page about an alert when there is one, or Weather.
    public static func weather(alert page: URL?) -> WidgetLink {
        guard let page, isApplePage(page) else { return .weather }
        return .alert(page)
    }

    private static let scheme = "decentdigest"
    private static let host = "widget"

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = Self.host
        switch self {
        case .event(let date):
            parts.path = "/event"
            parts.queryItems = [URLQueryItem(name: "at", value: String(date.timeIntervalSinceReferenceDate))]
        case .todo(let id):
            parts.path = "/todo"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        case .weather:
            parts.path = "/weather"
        case .alert(let page):
            parts.path = "/alert"
            parts.queryItems = [URLQueryItem(name: "page", value: page.absoluteString)]
        }
        return parts.url ?? URL(string: "\(Self.scheme)://\(Self.host)")!
    }

    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == Self.scheme, parts.host == Self.host else { return nil }
        let value = parts.queryItems?.first?.value
        switch parts.path {
        case "/event":
            guard let seconds = value.flatMap(Double.init), seconds.isFinite else { return nil }
            self = .event(Date(timeIntervalSinceReferenceDate: seconds))
        case "/todo":
            guard let value, !value.isEmpty else { return nil }
            self = .todo(value)
        case "/weather":
            self = .weather
        case "/alert":
            // Anything can open this address, so only Apple's own pages are passed on.
            guard let page = value.flatMap(URL.init(string:)), Self.isApplePage(page) else { return nil }
            self = .alert(page)
        default:
            return nil
        }
    }

    private static func isApplePage(_ page: URL) -> Bool {
        guard page.scheme == "https", let host = page.host()?.lowercased() else { return false }
        return host == "apple.com" || host.hasSuffix(".apple.com")
    }
}
