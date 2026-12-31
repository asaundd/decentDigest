import DigestCore
import SwiftUI
import UIKit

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

private struct ArrivalTitle: View {
    @Environment(\.scrollHold) private var scrollHold
    @Environment(\.widgetArrival) private var arrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let scrollHold {
            ArrivalScroller(scrollHold: scrollHold, jumps: reduceMotion)
                .frame(height: 1)
                .id(arrival?.id)
                .accessibilityHidden(true)
        }
    }
}

private struct ArrivalRow: View {
    @Environment(\.scrollHold) private var scrollHold

    var body: some View {
        if let scrollHold {
            ArrivalRowMarker(scrollHold: scrollHold)
                .accessibilityHidden(true)
        }
    }
}

private struct ArrivalRowMarker: UIViewRepresentable {
    var scrollHold: ScrollHold

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        scrollHold.arrivingRow = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private struct ArrivalScroller: UIViewRepresentable {
    var scrollHold: ScrollHold
    var jumps: Bool

    func makeUIView(context: Context) -> ArrivalScrollView {
        ArrivalScrollView(scrollHold: scrollHold, jumps: jumps)
    }

    func updateUIView(_ view: ArrivalScrollView, context: Context) {}
}

/// Sits behind a section's title and scrolls the page until the title is at the top, in one motion.
/// Each frame aims at where the title is now, so a row opening or a new forecast changing the height
/// above it never needs a second scroll. (SwiftUI's own scrolling aims once, at where it was.) It keeps
/// the title there while the tap is being answered, unless the reader touches the page.
private final class ArrivalScrollView: UIView {
    private static let duration: CFTimeInterval = 0.45

    private let scrollHold: ScrollHold
    private let jumps: Bool
    private let made = Date.now
    private var link: CADisplayLink?
    /// The row opens, and the page settles, before this.
    private var startTime: CFTimeInterval?
    private var startOffset: CGFloat?
    private var hasRoom = false

    init(scrollHold: ScrollHold, jumps: Bool) {
        self.scrollHold = scrollHold
        self.jumps = jumps
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The link keeps this view alive until it is stopped.
        stop()
        guard window != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    private var page: UIScrollView? {
        var view = superview
        while let one = view {
            if let page = one as? UIScrollView { return page }
            view = one.superview
        }
        return nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let page, !page.isTracking, scrollHold.touchedAt < made else { return stop() }
        let now = link.targetTimestamp
        guard let startTime else {
            startTime = now + 0.1
            return
        }
        guard now >= startTime else { return }

        let rowBottom = scrollHold.arrivingRow.map { $0.convert($0.bounds, to: nil).maxY }
        let distance = scrollHold.distanceToTop(ofTitle: convert(bounds, to: nil).minY, rowBottom: rowBottom)
        if !hasRoom {
            hasRoom = true
            // Near the foot of the page, room goes under it first, so the title can reach the top.
            if scrollHold.makeRoom(toScroll: distance) {
                self.startTime = now + 0.05
                return
            }
        }
        guard let startOffset else {
            startOffset = page.contentOffset.y
            self.startTime = now
            return
        }
        let part = jumps ? 1 : min(1, (now - startTime) / Self.duration)
        // Eases in and out.
        let eased = part * part * (3 - 2 * part)
        let target = page.contentOffset.y + distance
        let offset = startOffset + (target - startOffset) * eased
        if abs(offset - page.contentOffset.y) > 0.3 { page.contentOffset.y = offset }
    }
}
