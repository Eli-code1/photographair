import IndoorAirMapperCore
import SwiftUI

/// Task 104, the guide's first version: the small round arrow at the screen's edge pointing the way to the CO2
/// sensor's spot (`EdgePointer` in the package). A 44 pt dark see-through disc with a white chevron, on the side to
/// turn to. It is status, not a button: taps go through it. VoiceOver reads the side ("Green spot to your left").
struct CO2GuideEdgeArrow: View {
    let pointer: EdgePointer.Pointer
    var identifier = "annotate.co2Guide.arrow"
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let size = CGFloat(CO2GuideConstants.arrowDiameterPoints)

    var body: some View {
        ZStack {
            // Task 119 (audit m3): solid with Reduce Transparency.
            Circle().fill(.black.opacity(reduceTransparency ? 1 : 0.6))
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

/// Task 116 (the owner, build 99: "something bigger that really clues someone in, like this is, you need to look this
/// way"): the big arrow at the screen's edge while neither the floor arrows nor the spot are on the screen
/// (`CO2GuideTurnCue` in the package), with one calm line under it. It fades in, grows into place once (not with Reduce
/// Motion), and fades out as soon as the arrows or the spot come into view. Status, not a button: taps go through.
struct CO2GuideTurnCueView: View {
    let cue: CO2GuideTurnCue.Cue
    var reduceMotionOverride = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hasGrown = false

    private static let size = CGFloat(CO2GuideTurnCue.diameterPoints)
    private var reduceMotion: Bool { systemReduceMotion || reduceMotionOverride }
    /// Review m3: solid with Reduce Transparency.
    private var fill: Double { reduceTransparency ? 1 : 0.62 }

    var body: some View {
        GeometryReader { geometry in
            let x = CGFloat(cue.pointer.position.x)
            let y = CGFloat(cue.pointer.position.y)
            // Review m3: the line follows the text size and wraps inside the screen; it sits on the side of the disc
            // toward the screen's middle, so it never reaches the panel at the bottom or Done at the top.
            let lineWidth = min(CGFloat(CO2GuideTurnCue.lineHalfWidthPoints) * 2 + 80, geometry.size.width - 24)
            let lineX = min(max(x, lineWidth / 2 + 12), max(geometry.size.width - lineWidth / 2 - 12, lineWidth / 2 + 12))
            // Second review S3: the package's rule, so it holds still across the edge of "behind".
            let below = CO2GuideTurnCue.lineIsBelow(pointerY: Float(y), height: Float(geometry.size.height))
            ZStack {
                ZStack {
                    Circle().fill(.black.opacity(fill))
                    Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2.5)
                    // Task 119 (audit m2): the same chevron as the edge arrow and the floor.
                    Image(systemName: "chevron.right")
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(.white)
                        .rotationEffect(.radians(Double(cue.pointer.angle)))
                }
                .frame(width: Self.size, height: Self.size)
                .shadow(color: .black.opacity(0.45), radius: 6)
                .scaleEffect(hasGrown || reduceMotion ? 1 : 0.8)
                // Review S6: one label that says what the arrow points at and on which side.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(CO2GuideTurnCue.label(for: cue)))
                .accessibilityIdentifier("annotate.co2Guide.turnCue")
                .position(x: x, y: y)
                Text(CO2GuideTurnCue.line(for: cue.kind))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(reduceTransparency ? 1 : 0.6), in: RoundedRectangle(cornerRadius: 14))
                    .frame(width: lineWidth)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    // The disc says the same to VoiceOver.
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: below ? .topLeading : .bottomLeading)
                    .offset(x: lineX - lineWidth / 2,
                            y: below ? y + Self.size / 2 + 8 : -(geometry.size.height - (y - Self.size / 2 - 8)))
                    .accessibilityIdentifier("annotate.co2Guide.turnCue.line")
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            // One gentle grow into place when it first shows, never a flash or a repeat.
            guard !reduceMotion else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { hasGrown = true }
        }
    }
}

/// Reads only the arrow, so a turning iPad redraws the arrow and not the whole screen (as `AnnotateHighlightLayer`).
/// Task 116: the big arrow takes the small one's place while it shows.
struct CO2GuideArrowLayer: View {
    let guide: CO2GuideModel

    var body: some View {
        ZStack {
            if let cue = guide.turnCue {
                CO2GuideTurnCueView(cue: cue)
                    .transition(.opacity)
            } else if let pointer = guide.arrow {
                CO2GuideEdgeArrow(pointer: pointer)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: guide.turnCue?.kind)
        // Task 119 (audit S9): the arrows glide between looks (15 a second) instead of ticking along the edge.
        .animation(.linear(duration: 1 / Double(CO2GuideConstants.ghostLooksPerSecond)), value: guide.arrow?.position)
        .animation(.linear(duration: 1 / Double(CO2GuideConstants.ghostLooksPerSecond)), value: guide.turnCue?.pointer.position)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// The panel while the CO2 sensor is placed: one hint line, Cancel, Another Spot (only with two spots or more) and
/// Place Here, the screen's one prominent button. Used by the camera screen and the harness alike.
struct CO2GuidePanel: View {
    /// Task 120 (audit S3): nil while the iPad's place is checked, when the banner above says what to do.
    let hint: String?
    var aimLine: String?
    let showsAnotherSpot: Bool
    let canPlace: Bool
    let onCancel: () -> Void
    let onAnotherSpot: () -> Void
    let onPlace: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if let hint {
                Text(hint)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("annotate.hint")
            }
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
        // Task 120 (audit m12): kept in its place while hidden, so Place Here never slides under a finger.
        if showsAnotherSpot {
            Button(CO2GuideText.anotherSpot, action: onAnotherSpot)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("annotate.anotherSpot")
        } else {
            Button(CO2GuideText.anotherSpot) {}
                .buttonStyle(.borderless)
                .hidden()
        }
        Button(CO2GuideText.placeHere, action: onPlace)
            .buttonStyle(.borderedProminent)
            .disabled(!canPlace)
            .accessibilityIdentifier("annotate.place")
    }
}
