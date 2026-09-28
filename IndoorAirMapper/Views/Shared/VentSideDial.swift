import SwiftUI
import IndoorAirMapperCore

/// A round dial with eight positions, drawn from above (ceiling and floor) or facing the wall.
/// The nearest walls are drawn as lines at the rim, their labels outside the lines, where
/// `VentDialGeometry` keeps them clear of every position at any text size. Drag the pointer or
/// tap a position.
struct VentSideDial: View {
    let selected: VentDialPosition?
    let landmarks: [VentDialLandmark]
    let identifierPrefix: String
    let pick: (VentDialPosition) -> Void

    private typealias Geometry = VentDialGeometry
    private var side: CGFloat { CGFloat(Geometry.coreSide) }

    var body: some View {
        VentDialLayout {
            core
            ForEach(Array(landmarks.enumerated()), id: \.offset) { index, landmark in
                Text(landmark.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("\(identifierPrefix).dial.label.\(index)")
                    .layoutValue(key: DialLabelDirection.self, value: landmark.dialPoint)
            }
        }
    }

    /// The circle, the wall lines, the pointer, and the eight positions, in a fixed square.
    private var core: some View {
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = CGFloat(Geometry.radius)
        return ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.5), lineWidth: 1.5)
                .frame(width: radius * 2, height: radius * 2)
                .position(center)
            ForEach(Array(landmarks.enumerated()), id: \.offset) { _, landmark in
                wallLine(landmark, center: center)
            }
            if let selected {
                pointer(to: selected, center: center, radius: radius)
            }
            RoundedRectangle(cornerRadius: 2)
                .stroke(Color.primary, lineWidth: 2)
                .frame(width: 18, height: 18)
                .position(center)
            ForEach(VentDialPosition.allCases, id: \.self) { position in
                positionButton(position, center: center, radius: radius)
            }
        }
        .frame(width: side, height: side)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8).onChanged { value in
                // Screen y grows downward; the dial's y grows toward the top.
                let point = SIMD2<Float>(Float(value.location.x - center.x), Float(center.y - value.location.y))
                if let position = VentDialPosition.nearest(to: point), position != selected { pick(position) }
            }
        )
    }

    private func screenPoint(_ dial: SIMD2<Float>, center: CGPoint, distance: CGFloat = 1) -> CGPoint {
        CGPoint(x: center.x + CGFloat(dial.x) * distance, y: center.y - CGFloat(dial.y) * distance)
    }

    private func positionButton(_ position: VentDialPosition, center: CGPoint, radius: CGFloat) -> some View {
        let isSelected = position == selected
        let dot = CGFloat(Geometry.positionDotRadius * 2)
        let hit = CGFloat(Geometry.positionHitHalfSide * 2)
        return Button {
            pick(position)
        } label: {
            Circle()
                .fill(isSelected ? Color.accentColor : Color(.systemBackground))
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                .frame(width: dot, height: dot)
                .frame(width: hit, height: hit)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .position(screenPoint(position.dialPoint, center: center, distance: radius))
        .accessibilityLabel(VentDialLandmarks.name(of: position, landmarks: landmarks))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix).dial.\(position.title)")
    }

    private func pointer(to position: VentDialPosition, center: CGPoint, radius: CGFloat) -> some View {
        let end = screenPoint(position.dialPoint, center: center, distance: radius - 14)
        return Path { path in
            path.move(to: center)
            path.addLine(to: end)
        }
        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    /// A wall: a short line across the direction it lies in.
    private func wallLine(_ landmark: VentDialLandmark, center: CGPoint) -> some View {
        let (start, end) = Geometry.wallLine(direction: landmark.dialPoint)
        return Path { path in
            path.move(to: screenPoint(start, center: center))
            path.addLine(to: screenPoint(end, center: center))
        }
        .stroke(Color.primary, lineWidth: CGFloat(Geometry.wallLineWidth))
        .accessibilityHidden(true)
    }
}

/// The direction on the dial of a wall label (x right, y up); nil for the dial itself.
private struct DialLabelDirection: LayoutValueKey {
    static let defaultValue: SIMD2<Float>? = nil
}

/// Puts the dial in the middle of the width it is offered and each wall label outside its wall
/// line (`VentDialGeometry.labelCenter`). A label wraps to the width left beside the dial, and
/// the whole is as tall as the dial and its labels need.
private struct VentDialLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = extent(of: labelFrames(subviews: subviews, width: proposal.width))
        let width = max(proposal.width ?? 0, 2 * max(abs(all.minX), abs(all.maxX)))
        return CGSize(width: width, height: all.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let labels = labelFrames(subviews: subviews, width: bounds.width)
        let all = extent(of: labels)
        // The dial's center: the middle of the width, and low enough that the top label fits.
        let origin = CGPoint(x: bounds.midX, y: bounds.minY - all.minY)
        let core = Self.coreFrame
        for subview in subviews where subview[DialLabelDirection.self] == nil {
            subview.place(at: CGPoint(x: origin.x + core.minX, y: origin.y + core.minY), proposal: ProposedViewSize(core.size))
        }
        for label in labels {
            label.subview.place(at: CGPoint(x: origin.x + label.frame.minX, y: origin.y + label.frame.minY), proposal: ProposedViewSize(label.frame.size))
        }
    }

    /// The dial square, centered on the origin.
    private static var coreFrame: CGRect {
        let side = CGFloat(VentDialGeometry.coreSide)
        return CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
    }

    private func extent(of labels: [(subview: LayoutSubview, frame: CGRect)]) -> CGRect {
        labels.reduce(Self.coreFrame) { $0.union($1.frame) }
    }

    /// Each label's frame around the dial's center, in screen orientation (y down).
    private func labelFrames(subviews: Subviews, width: CGFloat?) -> [(subview: LayoutSubview, frame: CGRect)] {
        // Without an offered width, labels may be as wide as a form row on a small iPad.
        let available = Float(width ?? 500)
        return subviews.compactMap { subview in
            guard let direction = subview[DialLabelDirection.self] else { return nil }
            let maximum = CGFloat(VentDialGeometry.labelMaximumWidth(direction: direction, availableWidth: available))
            let size = subview.sizeThatFits(ProposedViewSize(width: maximum, height: nil))
            let center = VentDialGeometry.labelCenter(direction: direction, labelSize: SIMD2(Float(size.width), Float(size.height)))
            let frame = CGRect(x: CGFloat(center.x) - size.width / 2, y: -CGFloat(center.y) - size.height / 2, width: size.width, height: size.height)
            return (subview, frame)
        }
    }
}
