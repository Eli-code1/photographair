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
