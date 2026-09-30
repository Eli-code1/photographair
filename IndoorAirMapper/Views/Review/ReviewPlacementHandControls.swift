import SwiftUI
import IndoorAirMapperCore

/// Task 45: where a tap lands. No part is active until the person or the app picks one; a tap then
/// lands on what it hits, as before.
struct ReviewPlacementSurfacePicker: View {
    let model: RoomReviewModel
    let session: ReviewPlacementSession

    var body: some View {
        Picker("Lands on", selection: Binding(get: { session.surface }, set: { model.choosePlacementSurface($0) })) {
            ForEach(session.surfaceChoices) { surface in
                Text(surface.title).tag(Optional(surface))
                    .accessibilityIdentifier("review.place.surface.\(surface.rawValue)")
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .disabled(session.isSaving)
        .accessibilityIdentifier("review.place.surface")
    }
}

/// Task 45: the facing seen from above, as the screen shows the room. Dragging on it points the
/// front at the finger, in steps of 5 degrees.
struct ReviewFacingDial: View {
    let model: RoomReviewModel
    private static let size: CGFloat = 96

    var body: some View {
        let direction = model.placementDialDirection ?? SIMD2(0, 1)
        let radius = Self.size / 2
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.12))
            Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1)
            Path { path in
                let center = CGPoint(x: radius, y: radius)
                let tip = CGPoint(x: radius + CGFloat(direction.x) * (radius - 10), y: radius + CGFloat(direction.y) * (radius - 10))
                path.move(to: center)
                path.addLine(to: tip)
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            Circle()
                .fill(Color.accentColor)
                .frame(width: 14, height: 14)
                .offset(x: CGFloat(direction.x) * (radius - 10), y: CGFloat(direction.y) * (radius - 10))
            Circle().fill(Color.secondary).frame(width: 8, height: 8)
        }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    model.setPlacementYaw(fromDial: SIMD2(Float(value.location.x - radius), Float(value.location.y - radius)))
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Facing")
        .accessibilityValue(model.placementDialValue ?? "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.stepPlacementYaw(by: 1)
            case .decrement: model.stepPlacementYaw(by: -1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("review.place.dial")
    }
}
