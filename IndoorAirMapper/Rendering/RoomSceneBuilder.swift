import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Builds the whole 3D review scene as one entity tree: a parent per category (walls, doors,
/// windows, openings, floor, furniture, chairs, samplers, hvac, airflow, measurements, referencePoints), so
/// a "Show" toggle is a single `isEnabled` switch. Everything is drawn in the stored ARKit world
/// coordinates, meters, +Y up (spec §146, §147), with nothing moved to look tidier (spec §176).
@MainActor
enum RoomSceneBuilder {
    static let rootName = "roomScene"
    static let categoryNames = ["walls", "doors", "windows", "openings", "floor", "furniture", "chairs", "samplers", "hvac", "co2Sensors", "airflow", "measurements", "referencePoints"]
    /// Task 45: each piece of furniture is drawn hidden, faint, or as it is (`FurnitureLookRule`),
    /// found by this prefix and its object ID; the icon plate above it by `objectIconName`.
    static let objectNamePrefix = "object-"
    static let objectIconName = "objectIcon"

    private static let surfaceThickness: Float = 0.02
    /// Doors and windows are drawn a little thicker than walls so they show through the wall they sit in.
    static let insetThickness: Float = 0.05

    /// `furniture` holds designs computed ahead of time (off the main actor) by object ID; an object
    /// missing from it is designed here. `openings` (Task 30) gives each door and window its
    /// current state. Without it they are drawn as the scan left them. `co2Sensors` are the placed
    /// sensors the 3D review shows; no other screen passes them.
    static func build(
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        airflow: AirflowEstimate?,
        furniture: [UUID: FurnitureModel] = [:],
        openings: RoomOpenings = .empty,
        co2Sensors: [CO2SensorSpot] = []
    ) -> Entity {
        let root = Entity()
        root.name = rootName
        var categories: [String: Entity] = [:]
        for name in categoryNames {
            let category = Entity()
            category.name = name
            root.addChild(category)
            categories[name] = category
        }

        if let geometry {
            for surface in geometry.surfaces {
                guard let entity = surfaceEntity(surface, openings: openings) else { continue }
                categories[categoryName(for: surface.kind)]?.addChild(entity)
            }
            for object in geometry.objects {
                guard let entity = objectEntity(object, design: furniture[object.id]) else { continue }
                categories[FurnitureLookRule.isChair(object.category) ? "chairs" : "furniture"]?.addChild(entity)
            }
        }

        for sampler in annotations.samplers {
            categories["samplers"]?.addChild(AnnotationMarkerFactory.samplerMarker(for: sampler, geometry: geometry))
        }
        // Review of task 103 (should-fix 1): the room's vent model once for every vent, not twice per vent.
        let ventRoom = VentPlateDrawing.Room(geometry: geometry)
        for hvac in annotations.hvac {
            categories["hvac"]?.addChild(AnnotationMarkerFactory.hvacMarker(for: hvac, room: ventRoom))
        }
        for (index, spot) in co2Sensors.enumerated() {
            categories["co2Sensors"]?.addChild(AnnotationMarkerFactory.co2SensorMarker(at: spot.position.simd, spotIndex: index))
        }
        for measurement in annotations.measurements {
            categories["measurements"]?.addChild(AnnotationMarkerFactory.measurementMarker(for: measurement))
        }
        for point in annotations.referencePoints {
            categories["referencePoints"]?.addChild(AnnotationMarkerFactory.referencePointMarker(for: point))
        }
        if let airflow {
            for entity in AirflowRenderer.entities(for: airflow) {
                categories["airflow"]?.addChild(entity)
            }
        }
        return root
    }

    static func categoryName(for kind: SurfaceKind) -> String {
        switch kind {
        case .wall: return "walls"
        case .door: return "doors"
        case .window: return "windows"
        case .opening: return "openings"
        case .floor: return "floor"
        }
    }

    // MARK: Room shell

    /// A thin box in the surface's local XY plane, placed with its full stored transform. Nil for a
    /// zero-size or non-finite rectangle, which has nothing to draw.
    private static func surfaceEntity(_ surface: RoomSurface, openings: RoomOpenings) -> Entity? {
        let width = surface.dimensions.x
        let height = surface.dimensions.y
        guard width.isFinite, height.isFinite, width > 0.001, height > 0.001 else { return nil }
        let (color, opacity, depth): (UIColor, Float, Float) = {
            switch surface.kind {
            case .wall: return (RenderStyle.wall, 0.28, surfaceThickness)
            case .floor: return (RenderStyle.floor, 1, surfaceThickness)
            case .door: return (RenderStyle.door, 0.9, insetThickness)
            case .window: return (RenderStyle.window, 0.6, insetThickness)
            case .opening: return (RenderStyle.opening, 0.3, insetThickness)
            }
        }()
        if surface.kind == .door || surface.kind == .window {
            return OpeningRenderer.entity(for: surface, openings: openings, depth: depth)
        }
        var material = RenderStyle.lit(color, opacity: opacity)
        // Task 103: a see-through wall no longer writes depth. Drawn first, it kept every see-through thing behind it
        // from being drawn at all: an open window's pane tilted into the room vanished from outside, leaving only its
        // bars, and the part of a vent plate behind a wall was cut off. Solid things are drawn before it either way.
        if opacity < 1 { material.writesDepth = false }
        let entity = ModelEntity(mesh: .generateBox(width: width, height: height, depth: depth), materials: [material])
        // Task b112: the see-through walls and openings go first in the shared draw order, so what is drawn over
        // them (window panes, vent plates, facing arrows, labels) is never veiled by a wall drawn after it. Behind the
        // near wall the demo's window pane and a suggested spot's arrow lost a third of their contrast that way.
        if opacity < 1 {
            entity.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: RenderStyle.seeThroughSurfaceOrder))
        }
        entity.name = "surface-\(surface.id.uuidString)"
        entity.transform = Transform(matrix: surface.transform.simdMatrix)
        return entity
    }

    /// A piece of furniture drawn to fill the measured box exactly (same center, rotation, and
    /// size), with an icon plate above its top center. The plate lives in children only (an
    /// upright rig and a screen-scaled group), so the object's own stored transform never changes.
    private static func objectEntity(_ object: RoomObject, design: FurnitureModel?) -> Entity? {
        let size = object.dimensions.simd
        guard size.x.isFinite, size.y.isFinite, size.z.isFinite, size.min() > 0.001 else { return nil }
        let entity = Entity()
        entity.name = objectNamePrefix + object.id.uuidString
        entity.transform = Transform(matrix: object.transform.simdMatrix)
        entity.addChild(FurnitureRenderer.entity(for: design ?? FurnitureDesigner.model(category: object.category, size: size, attributes: object.attributes ?? [])))

        let rig = Entity()
        rig.name = objectIconName
        rig.position = SIMD3<Float>(0, size.y / 2, 0)
        rig.orientation = entity.orientation.inverse
        entity.addChild(rig)
        let head = Entity()
        head.name = AnnotationMarkerFactory.screenScaledName
        rig.addChild(head)
        let label = ObjectIconRenderer.iconLabel(RoomObjectPresentation.forCategory(object.category))
        label.position = SIMD3<Float>(0, 0.09, 0)
        head.addChild(label)
        return entity
    }
}
