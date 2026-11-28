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
                        .accessibilityValue(model.outlineSizeText ?? "")
                        // Task 141: the drag as steps, for VoiceOver and Switch Control.
                        .accessibilityActions {
                            ForEach(OutlineCornerStep.allCases, id: \.self) { step in
                                Button(step.name) { model.moveOutlineCorner(index, to: step.moved(corners[index])) }
                            }
                        }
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

/// Task 141: one step of an outline's corner, the way a drag would move it, for VoiceOver and Switch Control.
enum OutlineCornerStep: CaseIterable {
    case up, down, left, right

    static let points: CGFloat = 10

    var name: String {
        switch self {
        case .up: return CameraAccessibilityText.moveUp
        case .down: return CameraAccessibilityText.moveDown
        case .left: return CameraAccessibilityText.moveLeft
        case .right: return CameraAccessibilityText.moveRight
        }
    }

    func moved(_ point: CGPoint) -> CGPoint {
        switch self {
        case .up: return CGPoint(x: point.x, y: point.y - Self.points)
        case .down: return CGPoint(x: point.x, y: point.y + Self.points)
        case .left: return CGPoint(x: point.x - Self.points, y: point.y)
        case .right: return CGPoint(x: point.x + Self.points, y: point.y)
        }
    }
}

/// "Looks Right" and "Set Size Myself" under the outline.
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
