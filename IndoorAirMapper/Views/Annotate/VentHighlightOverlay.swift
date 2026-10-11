import IndoorAirMapperCore
import SwiftUI

/// Light outlines where the app found something that looks like a vent. Only the outlines take
/// touches; everything else goes to the view underneath. A tap marks one: solid, with a label.
struct VentHighlightOverlay: View {
    let highlights: [VentHighlight]
    let onTap: (UUID) -> Void

    var body: some View {
        #if DEBUG
        let _ = AnnotateRedrawCount.tick("highlights")
        #endif
        ZStack {
            ForEach(highlights, id: \.candidateID) { highlight in
                let corners = highlight.screenCorners.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                let shape = QuadShape(corners: corners)
                shape
                    .fill(Color.white.opacity(highlight.isMarked ? 0.25 : 0.05))
                    .overlay(shape.stroke(Color.white, style: StrokeStyle(lineWidth: highlight.isMarked ? 4 : 2, dash: highlight.isMarked ? [] : [8, 6])))
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .contentShape(shape)
                    .onTapGesture { onTap(highlight.candidateID) }
                    .accessibilityElement()
                    .accessibilityLabel(highlight.isMarked ? VentHighlightPlanner.markedLabel : "Possible vent")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("ventHighlight.\(highlight.candidateID.uuidString)")
                if highlight.isMarked {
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
