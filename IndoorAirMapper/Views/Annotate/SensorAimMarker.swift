import IndoorAirMapperCore
import SwiftUI

/// Task b89: the aim marker while the CO2 sensor is placed. Green with a checkmark on a good spot (task b91: and
/// over the one spot marked in a room where no top passes, "Best spot in this room"); amber with a symbol for the
/// first thing to move from (a bed, a chair, a window, a vent, an arrow for height) otherwise; one short line under
/// it ("A bit farther from the bed"). The plain cross while there's no point to judge. Place Here works wherever it
/// aims: the person may have no better spot.
///
/// Task 104, the guide's first version: quieter. Far away nothing is judged (the plain cross); on the green there is
/// no line (the check mark, the ghost on the green and Place Here say it; VoiceOver still hears "Good spot"); entering
/// the green the marker grows a little and settles in 0.15 s (a colour change only with Reduce Motion). Once placed
/// it shows the check mark. The line wraps with Larger Text.
struct SensorAimMarker: View {
    let aim: MonitorAim?
    /// Off on the green, where the check mark says it (`CO2GuidePhase.showsLine`).
    var showsLine = true
    var isPlaced = false
    /// Task 119 (audit S7): the sensor stands where the aim meets the surface and says good or not itself, so the marker
    /// steps back to a small dot at the very middle (where Place Here measures) and doesn't hide the sensor's screen.
    var stepsBack = false
    /// The harness sets it; the app follows the iPad's setting.
    var reduceMotionOverride: Bool?

    @Environment(\.accessibilityReduceMotion) private var reduceMotionSetting
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var grown = false

    private static let size: CGFloat = 54
    private static let smallSize: CGFloat = 14
    private static let amber = Color(red: 1.0, green: 0.72, blue: 0.0)
    /// Fix round 1: dark enough for the white checkmark to read in a bright room (about 5 to 1).
    private static let green = Color(red: 0.0, green: 0.48, blue: 0.20)

    private var reduceMotion: Bool { reduceMotionOverride ?? reduceMotionSetting }

    var body: some View {
        Group {
            if isPlaced {
                placedMarker
            } else if let aim {
                marker(aim)
            } else {
                AnnotateReticle()
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: aim?.line)
        .onChange(of: aim?.isGood == true) { _, isGood in
            guard isGood, !reduceMotion else { return }
            grown = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                grown = false
            }
        }
    }

    private var placedMarker: some View {
        disc(fill: Self.green, symbol: SensorSpotText.goodSymbol, symbolColor: .white)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(SensorSpotText.good))
            .accessibilityIdentifier("annotate.sensorAim")
            .allowsHitTesting(false)
    }

    private func disc(fill: Color, symbol: String, symbolColor: Color) -> some View {
        ZStack {
            Circle()
                .fill(fill)
                .opacity(0.9)
            Circle()
                .strokeBorder(.white.opacity(0.9), lineWidth: 2)
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(symbolColor)
        }
        .frame(width: Self.size, height: Self.size)
        .shadow(color: .black.opacity(0.5), radius: 3)
    }

    private func marker(_ aim: MonitorAim) -> some View {
        Group {
            if stepsBack {
                Circle()
                    .fill(aim.isGood ? Self.green : Self.amber)
                    .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2))
                    .frame(width: Self.smallSize, height: Self.smallSize)
                    .shadow(color: .black.opacity(0.5), radius: 2)
            } else {
                disc(fill: aim.isGood ? Self.green : Self.amber, symbol: aim.symbol, symbolColor: aim.isGood ? Color.white : Color.black.opacity(0.85))
            }
        }
            .scaleEffect(grown ? 1.15 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: grown)
            // Under the marker without moving it: the middle of the circle stays the middle of the screen, where
            // the Place button measures.
            .overlay(alignment: .top) {
                if showsLine {
                    Text(aim.line)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        // Task 119 (audit m3): solid with Reduce Transparency.
                        .background(.black.opacity(reduceTransparency ? 1 : 0.55), in: Capsule())
                        .frame(width: 320)
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(y: (stepsBack ? Self.smallSize : Self.size) + 8)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(aim.line))
            .accessibilityIdentifier("annotate.sensorAim")
            .allowsHitTesting(false)
    }
}
