import IndoorAirMapperCore
import SwiftUI

/// Light outlines where the app found something that looks like a vent. Only the outlines take
/// touches; everything else goes to the view underneath. A tap marks one: solid, with a label.
struct VentHighlightOverlay: View {
    /// Task 56: over RoomPlan's view during the scan only a thin teal outline, no label, no text,
    /// so RoomPlan's own coaching stays the only thing to read there. Task 58: a likely one is
    /// dashed, its opacity from the planner.
    enum Style {
        case annotation, scan
    }

    let highlights: [VentHighlight]
    var style: Style = .annotation
    /// Task 58: the insets of the view's safe area. The badges stay inside it.
    var safeArea = EdgeInsets()
    /// Task 58, during the scan: the X on an outline. Without it no badge is drawn.
    var onDismiss: ((UUID) -> Void)?
    /// Review of task 115, M1: the check on a marked outline, when it does something other than a tap inside it (it
    /// always takes the mark back). Without it the check is a tap inside the outline, as before.
    var onCheck: ((UUID) -> Void)?
    /// Review 2 of task 115, finding 2: outlines whose badge takes no taps now (one taps just brought up, while quick
    /// taps on it keep it), so a tap there reaches the outline or the camera view underneath.
    var quietBadges: Set<UUID> = []
    /// Task 58 fix 1: the frames of the screen's own controls, in this overlay's points. A badge
    /// never meets one: it moves to another corner, or is not drawn. Empty on the annotation screen.
    var keptClear: [CGRect] = []
    let onTap: (UUID) -> Void

    var body: some View {
        #if DEBUG
        let _ = AnnotateRedrawCount.tick("highlights")
        #endif
        ZStack {
            ForEach(highlights, id: \.candidateID) { highlight in
                let corners = highlight.screenCorners.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                let shape = QuadShape(corners: corners)
                outline(shape, highlight)
                    .contentShape(shape)
                    .onTapGesture { onTap(highlight.candidateID) }
                    .accessibilityElement()
                    .accessibilityLabel(highlight.isMarked ? VentHighlightPlanner.markedLabel : VentHighlightPlanner.possibleLabel)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("ventHighlight.\(highlight.candidateID.uuidString)")
                if style == .scan, let onDismiss {
                    badge(for: highlight, onDismiss: onDismiss)
                        // Task 121: after its outline in the accessibility order. On iOS 27 the outline's box answered
                        // for the badge's middle (by position the badge, on the outline's top corner, came first), so UI
                        // tests tapped the badge near the corner of its frame, outside the round area that takes taps,
                        // and since task 115 that tap reaches the camera view underneath.
                        .accessibilitySortPriority(-1)
                }
                if highlight.isMarked, style == .annotation {
                    Text(VentHighlightPlanner.markedLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .position(x: CGFloat(highlight.center.x), y: CGFloat(highlight.center.y))
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("ventHighlight.marked")
                }
            }
        }
        .ignoresSafeArea()
    }

    /// Task 58: one round button on the outline's top right corner. The X rejects the candidate;
    /// on a marked outline the check takes the mark back. No word on the screen.
    private func badge(for highlight: VentHighlight, onDismiss: @escaping (UUID) -> Void) -> some View {
        GeometryReader { geometry in
            let safe = VentHighlightBadgeLayout.SafeArea(
                minimum: SIMD2(Float(safeArea.leading), Float(safeArea.top)),
                maximum: SIMD2(Float(geometry.size.width - safeArea.trailing), Float(geometry.size.height - safeArea.bottom))
            )
            let clear = keptClear.map {
                VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(Float($0.minX), Float($0.minY)), maximum: SIMD2(Float($0.maxX), Float($0.maxY)))
            }
            if let center = VentHighlightBadgeLayout.center(of: highlight, in: safe, keptClear: clear) {
            let badge = highlight.badge
            Button {
                switch badge {
                case .dismiss: onDismiss(highlight.candidateID)
                case .check: (onCheck ?? onTap)(highlight.candidateID)
                }
            } label: {
                Image(systemName: badge.symbolName)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(badge == .check ? Color.white : Color.teal)
                    .frame(width: CGFloat(VentHighlightBadgeLayout.drawnDiameter), height: CGFloat(VentHighlightBadgeLayout.drawnDiameter))
                    .background(Circle().fill(badge == .check ? Color.teal : Color.black.opacity(0.55)))
                    .overlay(Circle().stroke(Color.teal, lineWidth: 1.5))
                    .frame(width: CGFloat(VentHighlightBadgeLayout.hitDiameter), height: CGFloat(VentHighlightBadgeLayout.hitDiameter))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(highlight.isMarked ? 1 : max(highlight.opacity, 0.75))
            .allowsHitTesting(!quietBadges.contains(highlight.candidateID))
            .position(x: CGFloat(center.x), y: CGFloat(center.y))
            .accessibilityLabel(badge.accessibilityLabel)
            .accessibilityIdentifier("ventBadge.\(badge.rawValue).\(highlight.candidateID.uuidString)")
            }
        }
    }

    @ViewBuilder
    private func outline(_ shape: QuadShape, _ highlight: VentHighlight) -> some View {
        switch style {
        case .annotation:
            shape
                .fill(Color.white.opacity(highlight.isMarked ? 0.25 : 0.05))
                .overlay(shape.stroke(Color.white, style: StrokeStyle(lineWidth: highlight.isMarked ? 4 : 2, dash: highlight.isMarked ? [] : [8, 6])))
                .shadow(color: .black.opacity(0.6), radius: 2)
        case .scan:
            // A marked one is filled lightly, so the tap is seen without a word on the screen.
            // Task 58: a likely one is dashed, and clearer the more often it was seen. A marked
            // one is drawn solid whatever it was.
            let dash: [CGFloat] = highlight.style == .likely && !highlight.isMarked ? [6, 5] : []
            shape
                .fill(Color.teal.opacity(highlight.isMarked ? 0.3 : 0))
                .overlay(shape.stroke(Color.teal, style: StrokeStyle(lineWidth: highlight.isMarked ? 3 : 1.5, dash: dash)))
                .opacity(highlight.isMarked ? 1 : highlight.opacity)
        }
    }
}

private struct QuadShape: Shape {
    let corners: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard corners.count == 4 else { return path }
        path.move(to: corners[0])
        for corner in corners.dropFirst() { path.addLine(to: corner) }
        path.closeSubpath()
        return path
    }
}

/// Task 58 fix 1: the frames, in global points, of what a vent badge must never cover on the
/// scan screen (its bars of buttons and lines). Each view that is kept clear reports its own.
struct VentBadgeKeptClearKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

extension View {
    /// Reports this view's frame so no vent badge is drawn over it.
    func keptClearOfVentBadges() -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: VentBadgeKeptClearKey.self, value: [geometry.frame(in: .global)])
        })
    }
}
