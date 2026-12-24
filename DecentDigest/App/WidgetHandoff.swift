import DigestCore
import SwiftUI
import UIKit
import WidgetKit

/// The app's side of the widget: hands it the reader's choices, and passes its taps on.
@MainActor
enum WidgetHandoff {
    /// Copies the reader's choices and the last forecast, then asks iOS to draw the widget again.
    /// Called when a new forecast arrives, and as the app goes to the background, so the widget matches
    /// what the reader just saw.
    static func publish(hasPlace: Bool) {
        guard let shared = UserDefaults(suiteName: SharedSettings.appGroup) else { return }
        SharedSettings.publish(to: shared, hasPlace: hasPlace)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A tap on an event, a to-do or the weather goes straight on to the app it comes from.
    static func open(_ url: URL) {
        switch WidgetLink(url) {
        case .event(let date):
            UIApplication.shared.open(AgendaLinks.calendar(at: date))
        case .todo(let id):
            guard let reminder = AgendaLinks.reminder(id: id) else {
                UIApplication.shared.open(AgendaLinks.reminders)
                return
            }
            Task {
                if await !UIApplication.shared.open(reminder) {
                    await UIApplication.shared.open(AgendaLinks.reminders)
                }
            }
        case .weather:
            UIApplication.shared.open(WeatherApp.url)
        case .alert(let page):
            UIApplication.shared.open(page)
        case nil:
            break
        }
    }
}
