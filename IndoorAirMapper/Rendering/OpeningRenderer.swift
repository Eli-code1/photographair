import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Draws one door or window in its current state from the package's drawing plan: a door swung
/// open about its hinge edge, a window with its lower sash raised, or both closed in the frame, with a small
/// plate carrying its name. The entity keeps the surface's stored transform; only its children
/// move, so the scanned position is never changed (spec §176).
@MainActor
enum OpeningRenderer {
    /// Task b85: the light that shows which door or window is open in the inspector. Built with
    /// the scene and hidden; the review switches it on and off with the selection.
    static let highlightName = "openingHighlight"

    private static let highlightMargin: Float = 0.03
    private static let outlineBar: Float = 0.03

    static func entity(for surface: RoomSurface, openings: RoomOpenings, depth: Float) -> Entity? {
        guard let plan = openings.drawingPlan(for: surface, depth: depth) else { return nil }
        let entity = Entity()
        entity.name = "surface-\(surface.id.uuidString)"
        entity.transform = Transform(matrix: surface.transform.simdMatrix)
        for part in plan.parts {
            guard let child = FurnitureRenderer.entity(for: part) else { continue }
            // Task b111: a window's soft blue glass is drawn with the see-through walls and after them, as the vent
            // plates are, so both sashes of an open window show from inside and outside the wall it is in.
            if part.material == .closedPane {
                child.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: 0))
            }
            entity.addChild(child)
        }
        // Screen scaled like the other plates, so it stays readable from across the room. On top
        // of the room, so a swung leaf or a sash never hides it.
        let group = Entity()
        group.name = AnnotationMarkerFactory.screenScaledName
        group.position = plan.namePlatePosition
        group.addChild(RenderStyle.label(plan.namePlate, textHeight: 0.07, drawsOnTop: true))
        entity.addChild(group)
        // Tapping a door or window selects it in the review, through the same hit test as markers.
        entity.generateCollisionShapes(recursive: true)
        // After the collision shapes, so the hidden light is never what a tap finds.
        entity.addChild(highlight(width: abs(surface.dimensions.x), height: abs(surface.dimensions.y), depth: depth))
        return entity
    }

    /// A see-through pane in the accent color over the opening's whole size, and a clear outline
    /// around its edge, both thick enough to show from either side. Unlit, so the light of the
    /// scene never washes it out; the outline draws over everything, so it shows from any angle.
    private static func highlight(width: Float, height: Float, depth: Float) -> Entity {
        let highlight = Entity()
        highlight.name = highlightName
        highlight.isEnabled = false
        let color = RenderStyle.selectedOpening
        let outerWidth = width + highlightMargin * 2
        let outerHeight = height + highlightMargin * 2
        let pane = ModelEntity(
            mesh: .generateBox(width: outerWidth, height: outerHeight, depth: depth + 0.02),
            materials: [RenderStyle.unlit(color, opacity: 0.45)]
        )
        pane.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: 1))
        highlight.addChild(pane)
        // Just under full opacity, to be drawn with the see-through walls and after them, as the
        // vent plates are.
        var outlineMaterial = RenderStyle.unlit(color, opacity: 0.99)
        outlineMaterial.readsDepth = false
        let barDepth = depth + 0.04
        let edges: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(0, outerHeight / 2, 0), SIMD3(outerWidth + outlineBar, outlineBar, barDepth)),
            (SIMD3(0, -outerHeight / 2, 0), SIMD3(outerWidth + outlineBar, outlineBar, barDepth)),
            (SIMD3(outerWidth / 2, 0, 0), SIMD3(outlineBar, outerHeight + outlineBar, barDepth)),
            (SIMD3(-outerWidth / 2, 0, 0), SIMD3(outlineBar, outerHeight + outlineBar, barDepth)),
        ]
        for (position, size) in edges {
            let edge = ModelEntity(mesh: .generateBox(size: size), materials: [outlineMaterial])
            edge.position = position
            edge.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: 2))
            highlight.addChild(edge)
        }
        return highlight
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
