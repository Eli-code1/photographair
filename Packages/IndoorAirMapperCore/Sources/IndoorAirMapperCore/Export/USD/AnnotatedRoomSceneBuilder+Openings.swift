import Foundation
import simd

// How doors and windows are drawn. The parts, the hinge, the swing, and the angles come from
// `OpeningDrawing`, which the 3D review of the app uses too, so an open door is open in both.
extension AnnotatedRoomSceneBuilder {
    /// Nil for a surface that is not a door or a window.
    static func opening(_ surface: RoomSurface, number: Int, openings: RoomOpenings) -> USDNode? {
        guard let plan = openings.drawingPlan(for: surface, depth: Drawing.panelThickness) else { return nil }
        let item = openings.item(for: surface.id)
        let title = surface.kind == .window ? "Window" : "Door"
        var attributes = [
            USDAttribute(name: "kind", value: surface.kind.rawValue),
            USDAttribute(name: "surfaceID", value: surface.id.uuidString),
            USDAttribute(name: "widthMeters", value: USDAWriter.number(abs(surface.dimensions.x))),
            USDAttribute(name: "heightMeters", value: USDAWriter.number(abs(surface.dimensions.y))),
            USDAttribute(name: "state", value: plan.state.rawValue),
            USDAttribute(name: "stateIs", value: stateSource(item, surface: surface)),
        ]
        if surface.kind == .window {
            attributes.append(USDAttribute(name: "paneTiltDegrees", value: USDAWriter.number(plan.paneTiltDegrees)))
        } else {
            attributes.append(USDAttribute(name: "leafAngleDegrees", value: USDAWriter.number(plan.leafAngleDegrees)))
        }
        attributes.append(USDAttribute(name: "hingeAndSwingAre", value: "guessed, the scan does not record them"))
        return USDNode(
            name: "\(title)_\(number)",
            displayName: item?.name ?? "\(title) \(number)",
            transform: surface.transform.simdMatrix,
            attributes: attributes,
            children: plan.parts.compactMap(node(for:))
        )
    }

    /// Where the state that is drawn comes from, in words for a reader of the file.
    private static func stateSource(_ item: RoomOpeningItem?, surface: RoomSurface) -> String {
        guard let item else {
            return surface.doorIsOpen == nil ? "not known" : "from the room scan"
        }
        switch item.resolved.basis {
        case .own: return "recorded in the app"
        case .roomWide: return "the answer given for the whole room"
        case .scan: return "from the room scan"
        case .none: return "not known"
        }
    }
}
