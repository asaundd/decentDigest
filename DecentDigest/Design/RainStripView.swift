import DigestCore
import SwiftUI

/// An alert at the start of the weather line: its name in bold, then the agency in parentheses.
enum AlertText {
    static func styled(_ line: AlertLine, linked: Bool) -> AttributedString {
        var text = AttributedString()
        for (index, alert) in line.named.enumerated() {
            if index > 0 { text += AttributedString(line.joiner) }
            var name = AttributedString(alert.name)
            name.inlinePresentationIntent = .stronglyEmphasized
            if linked { name.link = alert.page }
            text += name
        }
        return text + AttributedString(line.ending)
    }
}

/// The hours ahead as one thin strip, shaded where rain, snow or storms are expected, with a few
/// times under it. Shared by the digest and the Home Screen widget.
struct RainStripView: View {
    var strip: RainStrip
    var thickness: CGFloat
    /// Darker where it is heavier. Off, every wet hour looks the same.
    var showsStrength: Bool
    var labelFont: Font
    var labelColor: Color = Theme.secondary
    /// The clear and tinted widget looks keep only how see-through each part is.
    var isGlass = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                ForEach(strip.hours, id: \.date) { hour in
                    Rectangle().fill(color(hour.level))
                }
            }
            .frame(height: thickness)
            .clipShape(Capsule())
            HStack(spacing: 0) {
                ForEach(strip.hours, id: \.date) { hour in
                    // Each time starts at its hour and runs over the next ones, which have none.
                    Text(" ")
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) {
                            if let label = hour.label { Text(label).fixedSize() }
                        }
                }
            }
            .font(labelFont)
            .monospacedDigit()
            .foregroundStyle(labelColor)
        }
        // The words beside the temperature already say when it starts and stops.
        .accessibilityHidden(true)
    }

    private func color(_ level: RainLevel) -> Color {
        let shown = showsStrength ? level : min(level, .light)
        if isGlass { return .white.opacity(shown == .dry ? 0.3 : 0.8) }
        return switch shown {
        case .dry: Theme.stripDry
        case .light: Theme.stripLight
        case .moderate: Theme.stripModerate
        case .heavy: Theme.stripHeavy
        }
    }
}
