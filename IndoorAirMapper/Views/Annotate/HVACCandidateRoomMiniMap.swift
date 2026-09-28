import IndoorAirMapperCore
import SwiftUI

/// The small map in a corner of "Show in Room": the room from above, doors and windows as marks,
/// every candidate as a numbered dot, the chosen one highlighted, and the camera as a wedge.
/// The layout (turn, fit) is `HVACCandidateMiniMap` in the package; this only draws it.
struct HVACCandidateRoomMiniMap: View {
    static let side: CGFloat = 160

    let model: HVACCandidateRoomModel

    var body: some View {
        if let geometry = model.review.geometry, let layout = layout(geometry) {
            ZStack(alignment: .topLeading) {
                Path { path in
                    guard let first = layout.outline.first else { return }
                    path.move(to: first)
                    for point in layout.outline.dropFirst() { path.addLine(to: point) }
                    path.closeSubpath()
                }
                .fill(Color.white.opacity(0.9))
                .overlay(outlinePath(layout).stroke(Color.primary.opacity(0.7), lineWidth: 1.5))
                segments(layout.doors).stroke(Color.brown, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                segments(layout.windows).stroke(Color.cyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                if let camera = layout.camera {
                    wedge(at: camera.point, angle: camera.angleRadians)
                        .fill(Color.blue.opacity(0.35))
                    Circle().fill(Color.blue).frame(width: 6, height: 6).position(camera.point)
                }
                ForEach(layout.dots, id: \.id) { dot in
                    Text("\(dot.number)")
                        .font(.system(size: dot.isHighlighted ? 11 : 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .frame(width: dot.isHighlighted ? 18 : 14, height: dot.isHighlighted ? 18 : 14)
                        .background(Circle().fill(dot.isHighlighted ? Color.yellow : Color.orange.opacity(0.8)))
                        .overlay(Circle().stroke(Color.black.opacity(dot.isHighlighted ? 0.8 : 0), lineWidth: 1))
                        .position(dot.point)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement()
            .accessibilityLabel("Map of the room from above")
            .accessibilityValue(model.highlightedRow.map { HVACCandidateText.candidateTitle($0.number) } ?? "")
            .accessibilityIdentifier("hvacRoom.miniMap")
            .allowsHitTesting(false)
        }
    }

    private func layout(_ geometry: RoomGeometry) -> HVACCandidateMiniMap.Layout? {
        let markers = model.review.rows.map {
            HVACCandidateMiniMap.Marker(id: $0.id, number: $0.number, position: $0.candidate.center.simd, isHighlighted: $0.id == model.highlightedID)
        }
        let camera = HVACCandidateMiniMap.CameraMark(position: model.camera.position, forward: model.camera.target - model.camera.position)
        return HVACCandidateMiniMap.layout(room: geometry, markers: markers, camera: camera, size: CGSize(width: Self.side, height: Self.side))
    }

    private func outlinePath(_ layout: HVACCandidateMiniMap.Layout) -> Path {
        Path { path in
            guard let first = layout.outline.first else { return }
            path.move(to: first)
            for point in layout.outline.dropFirst() { path.addLine(to: point) }
            path.closeSubpath()
        }
    }

    private func segments(_ lines: [(CGPoint, CGPoint)]) -> Path {
        Path { path in
            for line in lines {
                path.move(to: line.0)
                path.addLine(to: line.1)
            }
        }
    }

    /// A 50 degree wedge, about the view's horizontal field, pointing where the camera looks.
    private func wedge(at point: CGPoint, angle: CGFloat) -> Path {
        Path { path in
            let length: CGFloat = 26
            let half: CGFloat = 25 * .pi / 180
            path.move(to: point)
            path.addLine(to: CGPoint(x: point.x + length * cos(angle - half), y: point.y + length * sin(angle - half)))
            path.addLine(to: CGPoint(x: point.x + length * cos(angle + half), y: point.y + length * sin(angle + half)))
            path.closeSubpath()
        }
    }
}
