import SwiftUI
import IndoorAirMapperCore

/// "Which way does the air blow?": the plain choices for the vent's surface, a small drawing of
/// the chosen direction, and for the "side" choices a dial to pick which side. The mapping to the
/// stored pattern and direction is `VentDirectionMapping` in the package.
struct VentDirectionControl: View {
    @Binding var form: VentDirectionForm
    let landmarks: [VentDialLandmark]
    let identifierPrefix: String

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Which way the air blows")
                Text(form.selection.title)
                    .font(.headline)
                    .accessibilityIdentifier("\(identifierPrefix).direction.current")
                if form.isFromMeasurement {
                    Text("From the measurement")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("\(identifierPrefix).direction.fromMeasurement")
                }
                if form.selection == .custom {
                    Text("Kept as saved. Pick a choice below to replace it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VentDirectionDrawing(picture: VentDirectionPicture.make(for: form.selection, surface: form.frame.surface))
                .frame(width: 96, height: 72)
                .accessibilityHidden(true)
        }
        ForEach(form.choices, id: \.self) { choice in
            choiceRow(choice)
        }
        if let choice = form.choice, choice.needsSide {
            VStack(spacing: 8) {
                Text(form.frame.surface == .wall ? "Which side? Seen facing the wall." : "Which side? Seen from above.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                VentSideDial(selected: form.side, landmarks: landmarks, identifierPrefix: identifierPrefix) { form.pickSide($0) }
                    .frame(width: 240, height: 240)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func choiceRow(_ choice: VentDirectionChoice) -> some View {
        let isSelected = form.choice == choice
        return Button {
            form.choose(choice)
        } label: {
            HStack {
                Text(choice.title).foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix).direction.\(choice.rawValue)")
    }
}

/// A round dial with eight positions, drawn from above (ceiling and floor) or facing the wall.
/// The nearest walls are drawn as lines at the rim with their labels. Drag the pointer or tap a
/// position.
private struct VentSideDial: View {
    let selected: VentDialPosition?
    let landmarks: [VentDialLandmark]
    let identifierPrefix: String
    let pick: (VentDialPosition) -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let radius = size / 2 * 0.62
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.5), lineWidth: 1.5)
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
                ForEach(Array(landmarks.enumerated()), id: \.offset) { _, landmark in
                    wall(landmark, center: center, radius: radius)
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
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8).onChanged { value in
                    // Screen y grows downward; the dial's y grows toward the top.
                    let point = SIMD2<Float>(Float(value.location.x - center.x), Float(center.y - value.location.y))
                    if let position = VentDialPosition.nearest(to: point), position != selected { pick(position) }
                }
            )
        }
    }

    private func screenPoint(_ dial: SIMD2<Float>, center: CGPoint, distance: CGFloat) -> CGPoint {
        CGPoint(x: center.x + CGFloat(dial.x) * distance, y: center.y - CGFloat(dial.y) * distance)
    }

    private func positionButton(_ position: VentDialPosition, center: CGPoint, radius: CGFloat) -> some View {
        let isSelected = position == selected
        return Button {
            pick(position)
        } label: {
            Circle()
                .fill(isSelected ? Color.accentColor : Color(.systemBackground))
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                .frame(width: 22, height: 22)
                .frame(width: 44, height: 44)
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

    /// A wall at the rim: a short line across the direction it lies in, and its label outside.
    private func wall(_ landmark: VentDialLandmark, center: CGPoint, radius: CGFloat) -> some View {
        let middle = screenPoint(landmark.dialPoint, center: center, distance: radius + 16)
        let along = SIMD2<Float>(landmark.dialPoint.y, -landmark.dialPoint.x)
        let halfLength: CGFloat = 34
        let start = CGPoint(x: middle.x + CGFloat(along.x) * halfLength, y: middle.y - CGFloat(along.y) * halfLength)
        let end = CGPoint(x: middle.x - CGFloat(along.x) * halfLength, y: middle.y + CGFloat(along.y) * halfLength)
        return ZStack {
            Path { path in
                path.move(to: start)
                path.addLine(to: end)
            }
            .stroke(Color.primary, lineWidth: 3)
            Text(landmark.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize()
                .position(screenPoint(landmark.dialPoint, center: center, distance: radius + 32))
        }
        .accessibilityHidden(true)
    }
}

/// The vent on its surface, seen from the side or from the front, with arrows for the air.
private struct VentDirectionDrawing: View {
    let picture: VentDirectionPicture

    var body: some View {
        Canvas { context, size in
            let color = Color.accentColor
            var surface = Path()
            let vent: CGRect
            switch picture.view {
            case .ceilingFromSide:
                surface.move(to: CGPoint(x: 0, y: 6))
                surface.addLine(to: CGPoint(x: size.width, y: 6))
                vent = CGRect(x: size.width / 2 - 12, y: 6, width: 24, height: 5)
            case .floorFromSide:
                surface.move(to: CGPoint(x: 0, y: size.height - 6))
                surface.addLine(to: CGPoint(x: size.width, y: size.height - 6))
                vent = CGRect(x: size.width / 2 - 12, y: size.height - 11, width: 24, height: 5)
            case .wallFromSide:
                surface.move(to: CGPoint(x: 6, y: 0))
                surface.addLine(to: CGPoint(x: 6, y: size.height))
                vent = CGRect(x: 6, y: size.height / 2 - 12, width: 5, height: 24)
            case .wallFromFront:
                vent = CGRect(x: size.width / 2 - 14, y: size.height / 2 - 10, width: 28, height: 20)
            }
            context.stroke(surface, with: .color(.secondary), lineWidth: 2)
            context.stroke(Path(roundedRect: vent, cornerRadius: 1.5), with: .color(.primary), lineWidth: 2)
            let start = CGPoint(x: vent.midX, y: vent.midY)
            let length = min(size.width, size.height) * 0.55
            if picture.arrows.isEmpty {
                context.draw(Text("?").font(.title2.bold()).foregroundStyle(color), at: CGPoint(x: size.width / 2, y: size.height / 2 + 8))
            }
            for arrow in picture.arrows {
                let end = CGPoint(x: start.x + CGFloat(arrow.x) * length, y: start.y - CGFloat(arrow.y) * length)
                context.stroke(arrowPath(from: start, to: end), with: .color(color), lineWidth: 2)
            }
        }
    }

    private func arrowPath(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        let angle = atan2(end.y - start.y, end.x - start.x)
        for offset in [CGFloat.pi * 0.8, -CGFloat.pi * 0.8] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + 7 * cos(angle + offset), y: end.y + 7 * sin(angle + offset)))
        }
        return path
    }
}
