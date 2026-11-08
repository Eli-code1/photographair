import IndoorAirMapperCore
import SwiftUI

/// Task b89: the aim marker while the CO2 sensor is placed. Green with a checkmark on a good spot (task b91: and
/// over the one spot marked in a room where no top passes, "Best spot in this room"); amber with a symbol for the
/// first thing to move from (a bed, a chair, a window, a vent, an arrow for height) otherwise; one short line under
/// it ("Good spot, place it here", "A bit farther from the bed"). The plain cross while there's no point to judge.
/// Place Here works wherever it aims: the person may have no better spot.
struct SensorAimMarker: View {
    let aim: MonitorAim?

    private static let size: CGFloat = 54
    private static let amber = Color(red: 1.0, green: 0.72, blue: 0.0)
    /// Fix round 1: dark enough for the white checkmark to read in a bright room (about 5 to 1).
    private static let green = Color(red: 0.0, green: 0.48, blue: 0.20)

    var body: some View {
        Group {
            if let aim {
                marker(aim)
            } else {
                AnnotateReticle()
            }
        }
        .animation(.easeInOut(duration: 0.15), value: aim?.line)
    }

    private func marker(_ aim: MonitorAim) -> some View {
        ZStack {
            Circle()
                .fill(aim.isGood ? Self.green : Self.amber)
                .opacity(0.9)
            Circle()
                .strokeBorder(.white.opacity(0.9), lineWidth: 2)
            Image(systemName: aim.symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(aim.isGood ? Color.white : Color.black.opacity(0.85))
        }
        .frame(width: Self.size, height: Self.size)
        .shadow(color: .black.opacity(0.5), radius: 3)
        // Under the marker without moving it: the middle of the circle stays the middle of the screen, where
        // the Place button measures.
        .overlay(alignment: .top) {
            Text(aim.line)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.55), in: Capsule())
                .fixedSize()
                .offset(y: Self.size + 8)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(aim.line))
        .accessibilityIdentifier("annotate.sensorAim")
        .allowsHitTesting(false)
    }
}
