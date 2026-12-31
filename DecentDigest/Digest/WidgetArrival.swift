import DigestCore
import SwiftUI

/// A tap on a widget that the page is answering. Each has its own id, so tapping the same thing twice
/// is answered twice.
struct WidgetArrival: Equatable {
    var link: WidgetLink
    var id = UUID()
}

extension EnvironmentValues {
    /// Set by the digest while it answers a tap on a widget: the section opens the item and brings its
    /// own title to the top of the screen.
    @Entry var widgetArrival: WidgetArrival? = nil
}

extension View {
    /// Brings this section title to the top of the screen when a tap on a widget leads to its section.
    func arrivalTitle(_ isArriving: Bool) -> some View {
        background(alignment: .top) {
            if isArriving { ArrivalTitle() }
        }
    }

    /// Marks the row a tap on a widget opened, so a long list goes far enough past its title to show it.
    func arrivalRow(_ isArriving: Bool) -> some View {
        background {
            if isArriving { ArrivalRow() }
        }
    }
}

/// Once the row has opened, scrolls the title to the top. While the tap is being answered it stays
/// there, as when a new forecast above it changes height, unless the reader touches the page.
private struct ArrivalTitle: View {
    @Environment(\.scrollHold) private var scrollHold
    @Environment(\.widgetArrival) private var arrival
    @State private var place = TitlePlace()

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { place.top = $0 }
            .accessibilityHidden(true)
            .task(id: arrival) {
                do { try await stayAtTop() } catch {}
            }
    }

    private func stayAtTop() async throws {
        guard let scrollHold else { return }
        let start = Date.now
        // What iOS adds to or takes from the offset asked for, learned from where the page stops.
        var correction: CGFloat = 0
        try await Task.sleep(for: .milliseconds(100))
        while scrollHold.touchedAt < start {
            let distance = scrollHold.distanceToTop(ofTitle: place.top)
            guard abs(distance) > 2 else {
                try await Task.sleep(for: .milliseconds(100))
                continue
            }
            // Near the foot of the page, room goes under it first, so the title can reach the top.
            if scrollHold.makeRoom(toScroll: distance) {
                try await Task.sleep(for: .milliseconds(50))
            }
            let target = scrollHold.offset + distance
            scrollHold.scrollBy?(distance + correction)
            try await Task.sleep(for: .milliseconds(350))
            let miss = target - scrollHold.offset
            if abs(miss) <= scrollHold.topInset + 1 { correction += miss }
        }
    }
}

private struct ArrivalRow: View {
    @Environment(\.scrollHold) private var scrollHold

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { scrollHold?.arrivingRowBottom = $0 }
            .accessibilityHidden(true)
    }
}
