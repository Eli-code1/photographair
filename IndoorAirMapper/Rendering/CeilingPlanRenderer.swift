import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// The ceiling while it is the target of a tap (task 45): a see-through panel over the room, the
/// top edge of the walls, a fine grid, and a flat mark for every vent on it. Drawn only; it has no
/// collision shape, so it never takes a tap meant for a marker. Kept out of the room scene, so
/// showing or hiding it never rebuilds that scene.
@MainActor
enum CeilingPlanRenderer {
    static let name = "ceilingPlan"
    private static let outlineColor = UIColor(white: 0.25, alpha: 1)
    private static let gridColor = UIColor(white: 0.45, alpha: 1)
    private static let panelColor = UIColor(red: 0.80, green: 0.86, blue: 0.95, alpha: 1)
    /// See-through, so the room below stays visible in "3D" and the floor plan shows in "Top".
    private static let panelOpacity: Float = 0.18
    private static let outlineWidth: Float = 0.035
    private static let gridWidth: Float = 0.01
    /// The grid a little lighter than the outline, so the walls' top edge reads first.
    private static let gridOpacity: Float = 0.8
    private static let lineThickness: Float = 0.004
    /// Lines and marks lie just above the panel, so they read from above and through it from below.
    private static let lift: Float = 0.006
    private static let ventMarkThickness: Float = 0.008
    private static let ventMarkFallbackSize: Float = 0.3

    static func make() -> Entity {
        let root = Entity()
        root.name = name
        root.isEnabled = false
        return root
    }

    /// Rebuilt when the room or its vents change; `plan` nil empties it.
    static func rebuild(_ root: Entity, plan: CeilingPlan?, geometry: RoomGeometry?, hvac: [HVACAnnotation]) {
        root.children.removeAll()
        guard let plan, let geometry else { return }
        let panel = RenderStyle.unlit(panelColor, opacity: panelOpacity)
        for floor in geometry.surfaces where floor.kind == .floor {
            let size = floor.dimensions
            guard size.x > 0.01, size.y > 0.01 else { continue }
            let entity = ModelEntity(mesh: .generateBox(width: size.x, height: size.y, depth: 0.002), materials: [panel])
            var matrix = floor.transform.simdMatrix
            matrix.columns.3.y = plan.y
            entity.transform = Transform(matrix: matrix)
            root.addChild(entity)
        }
        let outline = RenderStyle.unlit(outlineColor)
        for segment in plan.outline {
            if let line = line(segment, y: plan.y + lift, width: outlineWidth, material: outline) { root.addChild(line) }
        }
        let grid = RenderStyle.unlit(gridColor, opacity: gridOpacity)
        for segment in plan.grid {
            if let line = line(segment, y: plan.y + lift, width: gridWidth, material: grid) { root.addChild(line) }
        }
        for vent in hvac where plan.ventIDs.contains(vent.id) {
            root.addChild(ventMark(vent, y: plan.y + lift * 2))
        }
    }

    /// A flat strip along the segment, at height `y`.
    private static func line(_ segment: CeilingPlan.Segment, y: Float, width: Float, material: UnlitMaterial) -> ModelEntity? {
        let flat = SIMD3<Float>(segment.end.x - segment.start.x, 0, segment.end.z - segment.start.z)
        let length = simd_length(flat)
        guard length.isFinite, length > 1e-3 else { return nil }
        let entity = ModelEntity(mesh: .generateBox(width: width, height: lineThickness, depth: length + width), materials: [material])
        let middle = (segment.start + segment.end) / 2
        entity.position = SIMD3(middle.x, y, middle.z)
        entity.orientation = simd_quatf(angle: atan2(flat.x, flat.z), axis: SIMD3(0, 1, 0))
        return entity
    }

    /// The vent's own size and turn, flat on the upper side of the ceiling, in its type's color.
    private static func ventMark(_ vent: HVACAnnotation, y: Float) -> Entity {
        let width = vent.widthMeters.map(Float.init) ?? ventMarkFallbackSize
        let height = vent.heightMeters.map(Float.init) ?? ventMarkFallbackSize
        let entity = ModelEntity(mesh: .generateBox(width: max(width, 0.05), height: max(height, 0.05), depth: ventMarkThickness), materials: [RenderStyle.unlit(RenderStyle.hvacColor(vent.type), opacity: 0.85)])
        var matrix = vent.transform.simdMatrix
        matrix.columns.3.y = y
        entity.transform = Transform(matrix: matrix)
        return entity
    }
}
