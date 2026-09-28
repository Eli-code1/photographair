import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Draws one door or window in its current state from the package's drawing plan: a door swung
/// open about its hinge edge, a window pane tilted in, or both closed in the frame, with a small
/// "?" plate when the state is not known. The entity keeps the surface's stored transform; only
/// its children move, so the scanned position is never changed (spec §176).
@MainActor
enum OpeningRenderer {
    static let questionMarkName = "openingQuestionMark"

    static func entity(for surface: RoomSurface, openings: RoomOpenings, depth: Float) -> Entity? {
        guard let plan = openings.drawingPlan(for: surface, depth: depth) else { return nil }
        let entity = Entity()
        entity.name = "surface-\(surface.id.uuidString)"
        entity.transform = Transform(matrix: surface.transform.simdMatrix)
        for part in plan.parts {
            if let child = FurnitureRenderer.entity(for: part) { entity.addChild(child) }
        }
        if plan.showsQuestionMark {
            // Screen scaled like the other plates, so it stays readable from across the room.
            let group = Entity()
            group.name = AnnotationMarkerFactory.screenScaledName
            group.position = plan.questionMarkPosition
            group.addChild(RenderStyle.label("?", textHeight: 0.12))
            entity.addChild(group)
        }
        // Tapping a door or window selects it in the review, through the same hit test as markers.
        entity.generateCollisionShapes(recursive: true)
        return entity
    }

    /// The surface a tapped entity belongs to, from the "surface-<uuid>" name of the drawn opening.
    static func surfaceID(of entity: Entity) -> UUID? {
        var current: Entity? = entity
        while let candidate = current {
            if candidate.name.hasPrefix("surface-"), let id = UUID(uuidString: String(candidate.name.dropFirst("surface-".count))) {
                return id
            }
            current = candidate.parent
        }
        return nil
    }
}
