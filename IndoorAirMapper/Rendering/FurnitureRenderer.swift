import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Turns the package's furniture part lists into entities. Meshes and materials are shared: plain
/// boxes and cylinders use one unit mesh each, scaled per part, and rounded boxes are cached by
/// size, so a room full of equal chairs builds each mesh once.
@MainActor
enum FurnitureRenderer {
    private static var unitBox: MeshResource?
    private static var unitCylinder: MeshResource?
    private static var roundedBoxes: [SIMD4<Float>: MeshResource] = [:]
    private static var materials: [FurnitureMaterial: PhysicallyBasedMaterial] = [:]

    /// Children for an object whose measured box is centered on the parent's origin.
    static func entity(for model: FurnitureModel) -> Entity {
        let group = Entity()
        group.name = "furniture.\(model.variant)"
        for part in model.parts {
            guard let entity = entity(for: part) else { continue }
            group.addChild(entity)
        }
        return group
    }

    static func entity(for part: FurniturePart) -> ModelEntity? {
        let material = self.material(part.material)
        let entity: ModelEntity
        switch part.shape {
        case let .box(size, cornerRadius):
            guard size.min() > 0.0005 else { return nil }
            if cornerRadius > 0.002, let mesh = roundedBox(size: size, radius: cornerRadius) {
                entity = ModelEntity(mesh: mesh, materials: [material])
            } else {
                entity = ModelEntity(mesh: box(), materials: [material])
                entity.scale = size
            }
        case let .cylinder(radius, height):
            guard radius > 0.0005, height > 0.0002, let mesh = cylinder() else { return nil }
            entity = ModelEntity(mesh: mesh, materials: [material])
            entity.scale = SIMD3(radius * 2, height, radius * 2)
        }
        entity.name = part.name
        entity.position = part.position
        if part.rotationRadians != 0 {
            entity.orientation = simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
        }
        return entity
    }

    static func triangleCount(of entity: Entity) -> Int {
        SamplerModelFactory.triangleCount(of: entity)
    }

    private static func box() -> MeshResource {
        if let unitBox { return unitBox }
        let mesh = MeshResource.generateBox(size: 1)
        unitBox = mesh
        return mesh
    }

    /// Unit diameter and height, so a scale of (2r, h, 2r) gives the part's size.
    private static func cylinder() -> MeshResource? {
        if let unitCylinder { return unitCylinder }
        let mesh = SamplerModelFactory.cylinder(radius: 0.5, height: 1, segments: 16)
        unitCylinder = mesh
        return mesh
    }

    /// One chamfer step per edge keeps a rounded box near 100 triangles.
    private static func roundedBox(size: SIMD3<Float>, radius: Float) -> MeshResource? {
        // Millimeter keys, so boxes that differ only by float noise share one mesh.
        let key = (SIMD4<Float>(size, radius) * 1000).rounded(.toNearestOrAwayFromZero)
        if let cached = roundedBoxes[key] { return cached }
        let mesh = SamplerModelFactory.roundedBox(size: size, radius: min(radius, size.min() / 2), bandSteps: 1)
        roundedBoxes[key] = mesh
        return mesh
    }

    private static func material(_ kind: FurnitureMaterial) -> PhysicallyBasedMaterial {
        if let cached = materials[kind] { return cached }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: SamplerModelFactory.color(kind.colorHex))
        material.roughness = .init(floatLiteral: kind.roughness)
        material.metallic = .init(floatLiteral: 0)
        if kind.opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: kind.opacity))
        }
        materials[kind] = material
        return material
    }
}
