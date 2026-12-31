import DigestCore
import Foundation
import WidgetKit

/// The app's side of the widget: hands it the reader's choices and the last forecast.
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
}
