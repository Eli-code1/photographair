import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// The see-through marker that shows where "Place Here" will put an annotation. It has no
/// collision shape, so it never takes a tap meant for a saved marker, and it is not part of the
/// room scene, so showing or moving it never rebuilds that scene.
///
/// For a sampler it also shows the device's true-scale box (so the person sees whether it fits on
/// the table) and, while it is raised above the surface below, the stand pole.
@MainActor
enum ReviewPlacementGhost {
    static let name = "placementGhost"
    private static let headName = "placementGhostHead"
    private static let surfaceMarkName = "placementGhostSurfaceMark"
    private static let bodyName = "placementGhostBody"
    private static let poleName = "placementGhostPole"
    /// Task 45: the "Front" arrow on the surface under a sampler ghost, turning with it.
    fileprivate static let facingRigName = "placementGhostFacing"
    fileprivate static let color = UIColor(red: 0.10, green: 0.55, blue: 0.95, alpha: 1)

    static func make() -> Entity {
        let root = Entity()
        root.name = name
        root.isEnabled = false
        // Turned so its local +Y is the surface normal; the head is then screen scaled.
        let head = Entity()
        head.name = headName
        root.addChild(head)

        let material = RenderStyle.unlit(color, opacity: 0.65)
        head.addChild(ModelEntity(mesh: .generateSphere(radius: 0.03), materials: [RenderStyle.unlit(color)]))
        // The disc and stem mark a point on a surface; a sampler shows its body instead.
        let surfaceMark = Entity()
        surfaceMark.name = surfaceMarkName
        head.addChild(surfaceMark)
        surfaceMark.addChild(ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.09), materials: [material]))
        let stem = ModelEntity(mesh: .generateCylinder(height: 0.22, radius: 0.007), materials: [material])
        stem.position = SIMD3<Float>(0, 0.11, 0)
        surfaceMark.addChild(stem)
        let tip = ModelEntity(mesh: .generateSphere(radius: 0.02), materials: [material])
        tip.position = SIMD3<Float>(0, 0.22, 0)
        surfaceMark.addChild(tip)

        let pole = ReviewStandPole.make()
        pole.name = poleName
        root.addChild(pole)
        return root
    }

    /// Placed exactly at the placement's position; only the head is scaled, as for saved markers.
    static func update(_ ghost: Entity, placement: RoomModelPlacement?, pole: SamplerStandPole?, apparentDistance: (SIMD3<Float>) -> Float, viewportHeight: Float, cameraRotation: simd_quatf) {
        guard let placement, placement.position.x.isFinite, placement.position.y.isFinite, placement.position.z.isFinite else {
            ghost.isEnabled = false
            return
        }
        ghost.isEnabled = true
        ghost.position = placement.position
        if let head = ghost.children.first(where: { $0.name == headName }) {
            head.orientation = RenderStyle.rotation(fromYTo: placement.normal)
            let distance = apparentDistance(placement.position)
            head.scale = SIMD3<Float>(repeating: ReviewMarkerScale.scale(distanceMeters: distance, viewportHeightPoints: viewportHeight, verticalFOVRadians: RoomReviewModel.verticalFOVRadians))
            head.children.first { $0.name == surfaceMarkName }?.isEnabled = placement.mounting == nil
        }
        updateBody(of: ghost, placement: placement)
        updateFacingArrow(of: ghost, placement: placement, cameraRotation: cameraRotation)
        if let poleEntity = ghost.children.first(where: { $0.name == poleName }) {
            ReviewStandPole.update(poleEntity, pole: pole, relativeTo: placement.position)
        }
    }

    /// True scale, never screen scaled. Rebuilt only when the sampler type changes its size.
    private static func updateBody(of ghost: Entity, placement: RoomModelPlacement) {
        let existing = ghost.children.first { $0.name.hasPrefix(bodyName) }
        guard let mounting = placement.mounting, let size = SamplerMount.body(forSamplerType: placement.samplerType).size else {
            existing?.removeFromParent()
            return
        }
        // Named by type, so the mesh is only rebuilt when the type changes.
        let wantedName = "\(bodyName).\(placement.samplerType ?? "")"
        let body: Entity
        if let existing, existing.name == wantedName {
            body = existing
        } else {
            existing?.removeFromParent()
            let model = ModelEntity(mesh: .generateBox(size: size, cornerRadius: 0.005), materials: [RenderStyle.unlit(color, opacity: 0.3)])
            model.name = wantedName
            ghost.addChild(model)
            body = model
        }
        let offset = SamplerMount.body(forSamplerType: placement.samplerType).centerOffset(for: mounting)
        // The stored pose: upright, local Z its front (away from the wall when hung on one).
        let rotation = (try? placement.transform()).map { simd_quatf($0.simdMatrix) } ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        body.orientation = rotation
        body.position = rotation.act(offset)
    }
}

extension ReviewPlacementGhost {
    /// Lies on the surface below (the floor under a stand), pointing the way the front faces.
    /// Rebuilt only when the sampler type changes its footprint.
    fileprivate static func updateFacingArrow(of ghost: Entity, placement: RoomModelPlacement, cameraRotation: simd_quatf) {
        let existing = ghost.children.first { $0.name.hasPrefix(facingRigName) }
        guard placement.mounting == .standing, let facing = placement.facing, let size = SamplerMount.body(forSamplerType: placement.samplerType).size else {
            existing?.removeFromParent()
            return
        }
        let wantedName = "\(facingRigName).\(placement.samplerType ?? "")"
        let rig: Entity
        if let existing, existing.name == wantedName {
            rig = existing
        } else {
            existing?.removeFromParent()
            rig = Entity()
            rig.name = wantedName
            let footprint = max(size.x, size.z)
            rig.addChild(SamplerFacingArrow.make(start: SamplerFacingArrow.start(footprint: footprint), surfaceY: 0, style: .filled(color)))
            ghost.addChild(rig)
        }
        rig.position = SIMD3<Float>(0, placement.hit.position.y - placement.position.y, 0)
        rig.orientation = simd_quatf(angle: atan2(facing.x, facing.z), axis: SIMD3<Float>(0, 1, 0))
        SamplerFacingArrow.orientWords(in: rig, cameraRotation: cameraRotation)
    }
}

/// The quiet grey pole with a small foot under a sampler on a stand. An illustration only.
@MainActor
enum ReviewStandPole {
    private static let color = UIColor(white: 0.55, alpha: 1)
    private static let shaftName = "standShaft"
    private static let footName = "standFoot"

    static func make() -> Entity {
        let root = Entity()
        root.isEnabled = false
        let material = RenderStyle.lit(color)
        let shaft = ModelEntity(mesh: .generateCylinder(height: 1, radius: 0.008), materials: [material])
        shaft.name = shaftName
        root.addChild(shaft)
        let foot = ModelEntity(mesh: .generateCylinder(height: 0.006, radius: 0.06), materials: [material])
        foot.name = footName
        root.addChild(foot)
        return root
    }

    /// `origin` is the world position of the entity's parent, so the pole can live under the ghost.
    static func update(_ entity: Entity, pole: SamplerStandPole?, relativeTo origin: SIMD3<Float>) {
        guard let pole, pole.lengthMeters > 0 else {
            entity.isEnabled = false
            return
        }
        entity.isEnabled = true
        let top = pole.top - origin
        let bottom = pole.bottom - origin
        if let shaft = entity.children.first(where: { $0.name == shaftName }) {
            shaft.position = (top + bottom) / 2
            shaft.scale = SIMD3<Float>(1, pole.lengthMeters, 1)
        }
        entity.children.first { $0.name == footName }?.position = bottom
    }
}
