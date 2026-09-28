import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Builds the whole 3D review scene as one entity tree: a parent per category (walls, doors,
/// windows, openings, floor, furniture, samplers, hvac, airflow, measurements, referencePoints), so
/// a "Show" toggle is a single `isEnabled` switch. Everything is drawn in the stored ARKit world
/// coordinates, meters, +Y up (spec §146, §147), with nothing moved to look tidier (spec §176).
@MainActor
enum RoomSceneBuilder {
    static let rootName = "roomScene"
    static let categoryNames = ["walls", "doors", "windows", "openings", "floor", "furniture", "samplers", "hvac", "airflow", "measurements", "referencePoints"]

    private static let surfaceThickness: Float = 0.02
    /// Doors and windows are drawn a little thicker than walls so they show through the wall they sit in.
    private static let insetThickness: Float = 0.05

    static func build(geometry: RoomGeometry?, annotations: RoomAnnotations, airflow: AirflowEstimate?) -> Entity {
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
                guard let entity = surfaceEntity(surface) else { continue }
                categories[categoryName(for: surface.kind)]?.addChild(entity)
            }
            for object in geometry.objects {
                guard let entity = objectEntity(object) else { continue }
                categories["furniture"]?.addChild(entity)
            }
        }

        for sampler in annotations.samplers {
            categories["samplers"]?.addChild(AnnotationMarkerFactory.samplerMarker(for: sampler))
        }
        for hvac in annotations.hvac {
            categories["hvac"]?.addChild(AnnotationMarkerFactory.hvacMarker(for: hvac))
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
    private static func surfaceEntity(_ surface: RoomSurface) -> ModelEntity? {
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
        let entity = ModelEntity(mesh: .generateBox(width: width, height: height, depth: depth), materials: [RenderStyle.lit(color, opacity: opacity)])
        entity.name = "surface-\(surface.id.uuidString)"
        entity.transform = Transform(matrix: surface.transform.simdMatrix)
        return entity
    }

    private static func objectEntity(_ object: RoomObject) -> ModelEntity? {
        let size = object.dimensions.simd
        guard size.x.isFinite, size.y.isFinite, size.z.isFinite, size.min() > 0.001 else { return nil }
        let entity = ModelEntity(mesh: .generateBox(size: size), materials: [RenderStyle.lit(RenderStyle.furniture, opacity: 0.75)])
        entity.name = "object-\(object.id.uuidString)"
        entity.transform = Transform(matrix: object.transform.simdMatrix)
        return entity
    }
}
