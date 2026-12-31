import DigestCore
import SwiftUI

/// A tap on a widget that the page is answering. Each has its own id, so tapping the same thing twice
/// is answered twice.
struct WidgetArrival: Equatable {
    var link: WidgetLink
    var id = UUID()
}

extension EnvironmentValues {
    /// Set by the digest while it answers a tap on a widget: the section opens the item, and what it
    /// marks with `arrivalSpot` is brought into view.
    @Entry var widgetArrival: WidgetArrival? = nil
}

extension View {
    /// Brings this row or title into view when a tap on a widget leads to it.
    /// - Parameter room: how much of the page to keep in view above it.
    func arrivalSpot(_ isSpot: Bool, room: CGFloat = 24) -> some View {
        background(alignment: .top) {
            if isSpot { ArrivalSpot(room: room) }
        }
    }
}

/// Waits for the row to open and the page to settle, then scrolls to where it is.
private struct ArrivalSpot: View {
    var room: CGFloat

    @Environment(\.scrollHold) private var scrollHold
    @Environment(\.widgetArrival) private var arrival
    @State private var place = TitlePlace()

    var body: some View {
        Color.clear
            .frame(height: 1)
            .tracksPlace(in: place)
            .accessibilityHidden(true)
            .task(id: arrival) {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                scrollHold?.bringUp(top: place.top, below: room)
            }
    }
}
