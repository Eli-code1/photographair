import IndoorAirMapperCore
import SwiftUI

/// Task 104, the guide's first version: the small round arrow at the screen's edge pointing the way to the CO2
/// sensor's spot (`EdgePointer` in the package). A 44 pt dark see-through disc with a white chevron, on the side to
/// turn to. It is status, not a button: taps go through it. VoiceOver reads the side ("Green spot to your left").
struct CO2GuideEdgeArrow: View {
    let pointer: EdgePointer.Pointer
    var identifier = "annotate.co2Guide.arrow"

    private static let size = CGFloat(CO2GuideConstants.arrowDiameterPoints)

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.6))
            Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
            Image(systemName: "chevron.right")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(.radians(Double(pointer.angle)))
        }
        .frame(width: Self.size, height: Self.size)
        .shadow(color: .black.opacity(0.4), radius: 3)
        .position(x: CGFloat(pointer.position.x), y: CGFloat(pointer.position.y))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CO2GuideText.direction(pointer.side)))
        .accessibilityIdentifier(identifier)
    }
}

/// Reads only the arrow, so a turning iPad redraws the arrow and not the whole screen (as `AnnotateHighlightLayer`).
struct CO2GuideArrowLayer: View {
    let guide: CO2GuideModel

    var body: some View {
        ZStack {
            if let pointer = guide.arrow {
                CO2GuideEdgeArrow(pointer: pointer)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// The panel while the CO2 sensor is placed: one hint line, Cancel, Another Spot (only with two spots or more) and
/// Place Here, the screen's one prominent button. Used by the camera screen and the harness alike.
struct CO2GuidePanel: View {
    let hint: String
    var aimLine: String?
    let showsAnotherSpot: Bool
    let canPlace: Bool
    let onCancel: () -> Void
    let onAnotherSpot: () -> Void
    let onPlace: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(hint)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("annotate.hint")
            if let aimLine {
                Text(aimLine)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("annotate.aimLine")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons }
                VStack(spacing: 10) { buttons }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Cancel", action: onCancel)
            .buttonStyle(.bordered)
        if showsAnotherSpot {
            Button(CO2GuideText.anotherSpot, action: onAnotherSpot)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("annotate.anotherSpot")
        }
        Button(CO2GuideText.placeHere, action: onPlace)
            .buttonStyle(.borderedProminent)
            .disabled(!canPlace)
            .accessibilityIdentifier("annotate.place")
    }
}
