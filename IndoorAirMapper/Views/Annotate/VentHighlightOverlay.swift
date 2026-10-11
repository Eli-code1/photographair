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
                    .accessibilityLabel(highlight.isMarked ? VentHighlightPlanner.markedLabel : "Possible vent")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("ventHighlight.\(highlight.candidateID.uuidString)")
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
