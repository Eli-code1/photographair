import IndoorAirMapperCore
import SwiftUI

/// The outline found around the tap, or offered when none was found (task 47), drawn on the camera picture: four lines, a handle at each
/// corner, and the size to the centimeter. A handle can be dragged; the size follows. Only the
/// handles and the two buttons take touches.
struct VentOutlineOverlay: View {
    let model: AnnotateModel

    var body: some View {
        ZStack {
            if let corners = model.outlineScreenCorners {
                Path { path in
                    path.move(to: corners[0])
                    for corner in corners.dropFirst() { path.addLine(to: corner) }
                    path.closeSubpath()
                }
                .stroke(Color.yellow, lineWidth: 3)
                .shadow(color: .black.opacity(0.6), radius: 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .fill(Color.yellow)
                        .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle().inset(by: -12))
                        .position(corners[index])
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                                .onChanged { model.moveOutlineCorner(index, to: $0.location) }
                        )
                        .accessibilityElement()
                        .accessibilityLabel("Corner \(index + 1)")
                        .accessibilityIdentifier("annotate.outline.corner\(index)")
                }

                if let size = model.outlineSizeText {
                    Text(size)
                        .font(.headline.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .position(x: corners.map(\.x).reduce(0, +) / 4, y: (corners.map(\.y).min() ?? 0) - 26)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("annotate.outline.size")
                }
            }
        }
        .coordinateSpace(name: Self.space)
        .ignoresSafeArea()
    }

    static let space = "ventOutline"
}

/// "Looks right" and "Set size myself" under the outline.
struct VentOutlineButtons: View {
    let model: AnnotateModel

    var body: some View {
        VStack(spacing: 10) {
            // Task 47: an outline the app offered says plainly that the edges were not found.
            Text(model.reviewedOutlineOrigin == .offered ? VentOutlineTexts.offeredMessage : VentOutlineTexts.dragHint)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("annotate.outline.hint")
            HStack(spacing: 12) {
                Button(VentOutlineTexts.setSizeMyselfTitle) { model.declineOutline() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("annotate.outline.setSizeMyself")
                Button(VentOutlineTexts.looksRightTitle) { model.acceptOutline() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("annotate.outline.looksRight")
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
