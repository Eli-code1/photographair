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
    private static let arrowLengthMeters: Float = 0.5
    /// Streamlines are sampled every 0.1 m; drawing every third point keeps the entity count low
    /// while the curve still reads smoothly (spec §66: a few readable streamlines).
    private static let streamlinePointStride = 3
    private static let streamlineHeadEverySegments = 6

    /// `furniture` holds designs computed ahead of time (off the main actor) by object ID; an object
    /// missing from it is designed here.
    static func build(geometry: RoomGeometry?, annotations: RoomAnnotations, airflow: AirflowEstimate?, furniture: [UUID: FurnitureModel] = [:]) -> Entity {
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
                guard let entity = objectEntity(object, design: furniture[object.id]) else { continue }
                categories["furniture"]?.addChild(entity)
            }
        }

        for sampler in annotations.samplers {
            categories["samplers"]?.addChild(AnnotationMarkerFactory.samplerMarker(for: sampler, geometry: geometry))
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
            for entity in airflowEntities(airflow) {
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
    private static func surfaceEntity(_ surface: RoomSurface) -> Entity? {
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
            let entity = Entity()
            entity.name = "surface-\(surface.id.uuidString)"
            entity.transform = Transform(matrix: surface.transform.simdMatrix)
            for part in FurnitureDesigner.openingParts(kind: surface.kind, width: width, height: height, depth: depth) {
                if let child = FurnitureRenderer.entity(for: part) { entity.addChild(child) }
            }
            return entity
        }
        let entity = ModelEntity(mesh: .generateBox(width: width, height: height, depth: depth), materials: [RenderStyle.lit(color, opacity: opacity)])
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
        entity.name = "object-\(object.id.uuidString)"
        entity.transform = Transform(matrix: object.transform.simdMatrix)
        entity.addChild(FurnitureRenderer.entity(for: design ?? FurnitureDesigner.model(category: object.category, size: size, attributes: object.attributes ?? [])))

        let rig = Entity()
        rig.name = "objectIcon"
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

    // MARK: Airflow

    /// Arrows and streamlines as thin tubes with arrow heads, all in one color and never labeled
    /// with a number (spec §66, §67).
    private static func airflowEntities(_ estimate: AirflowEstimate) -> [Entity] {
        let material = RenderStyle.unlit(RenderStyle.airflow)
        let shaftMesh = MeshResource.generateCylinder(height: 1, radius: 0.014)
        let lineMesh = MeshResource.generateCylinder(height: 1, radius: 0.008)
        let headMesh = MeshResource.generateCone(height: 0.12, radius: 0.04)
        let smallHeadMesh = MeshResource.generateCone(height: 0.08, radius: 0.028)
        var entities: [Entity] = []

        for arrow in estimate.arrows {
            let origin = arrow.origin.simd
            let direction = arrow.direction.simd
            guard simd_length(direction) > 1e-4, origin.x.isFinite, origin.y.isFinite, origin.z.isFinite else { continue }
            let tip = origin + simd_normalize(direction) * arrowLengthMeters
            let arrowEntity = Entity()
            arrowEntity.name = "arrow-\(arrow.hvacID.uuidString)"
            if let shaft = RenderStyle.tube(from: origin, to: tip, mesh: shaftMesh, material: material) {
                arrowEntity.addChild(shaft)
            }
            arrowEntity.addChild(head(at: tip, direction: direction, mesh: headMesh, material: material))
            entities.append(arrowEntity)
        }

        for streamline in estimate.streamlines {
            let points = sampled(streamline.points.map(\.simd))
            guard points.count >= 2 else { continue }
            let line = Entity()
            line.name = "streamline-\(streamline.sourceHVACID.uuidString)"
            for index in 1..<points.count {
                let start = points[index - 1]
                let end = points[index]
                if let segment = RenderStyle.tube(from: start, to: end, mesh: lineMesh, material: material) {
                    line.addChild(segment)
                }
                let isLast = index == points.count - 1
                if (isLast || index % streamlineHeadEverySegments == 0), simd_length(end - start) > 1e-4 {
                    line.addChild(head(at: end, direction: end - start, mesh: smallHeadMesh, material: material))
                }
            }
            entities.append(line)
        }
        return entities
    }

    private static func sampled(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let finite = points.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        guard let last = finite.last else { return [] }
        var result = stride(from: 0, to: finite.count, by: streamlinePointStride).map { finite[$0] }
        if result.last != last { result.append(last) }
        return result
    }

    private static func head(at tip: SIMD3<Float>, direction: SIMD3<Float>, mesh: MeshResource, material: UnlitMaterial) -> ModelEntity {
        let cone = ModelEntity(mesh: mesh, materials: [material])
        cone.orientation = RenderStyle.rotation(fromYTo: direction)
        cone.position = tip
        return cone
    }
}
