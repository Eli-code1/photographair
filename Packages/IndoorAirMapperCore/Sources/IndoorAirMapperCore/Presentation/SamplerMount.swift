import Foundation
import simd

/// How a sampler sits on the surface it was dropped on in the 3D review. The stored position of a
/// sampler is its air intake (what the person aims at in live AR), so a sampler placed on a
/// surface is offset from the tapped point by the distance from its base or its back to its intake.
public enum SamplerMount {
    public enum Mounting: Equatable, Sendable {
        /// Base on the surface: a floor, a table top, a shelf, a gently sloped surface.
        case standing
        /// Back against the surface, facing into the room: a wall or a steep surface.
        case onBack
    }

    /// Up to 45 degrees of tilt a device still stands on a surface.
    private static let standingCosine: Float = cos(.pi / 4)

    public struct Body: Equatable, Sendable {
        public var intakeAboveBaseMeters: Float
        public var intakeInFrontOfBackMeters: Float
        /// Width (X), height (Y, base to top), depth (Z, back to front). Nil when not known.
        public var size: SIMD3<Float>?
        /// On a tripod: the intake above the bottom of the tripod mount, where the stand meets it.
        /// Nil for a type that can't go on a stand.
        public var intakeAboveTripodBaseMeters: Float? = nil

        public var topAboveIntakeMeters: Float {
            guard let size else { return 0 }
            return max(size.y - intakeAboveBaseMeters, 0)
        }

        /// How far the intake is in front of the middle of the device (the middle of its base,
        /// where a tripod screws in). Zero when the size is not known.
        public var intakeInFrontOfCenterMeters: Float {
            guard let size else { return 0 }
            return intakeInFrontOfBackMeters - size.z / 2
        }

        /// Center of the device's box relative to its intake, in a frame with Y up and Z the way its
        /// front faces (out of the surface it hangs on, or forward when it stands).
        public func centerOffset(for mounting: Mounting) -> SIMD3<Float> {
            guard let size else { return .zero }
            let vertical = size.y / 2 - intakeAboveBaseMeters
            switch mounting {
            case .standing, .onBack: return SIMD3<Float>(0, vertical, -intakeInFrontOfCenterMeters)
            }
        }
    }

    /// The Apollo's numbers match its drawn models (`SamplerCatalog.apollo(onTripod:)`, tested): the 119
    /// mm shell on two 3 mm rubber strips (estimated) or, on a tripod, on its 5 mm tripod mount; the grille
    /// 64 mm up the shell and 4.75 mm behind the front (logo) face, from the owner's video of
    /// 2026-11-02 and answers of 2026-11-03. The AerosolSense height is the one the controller gave
    /// for Task 24.
    public static func body(forSamplerType samplerType: String?) -> Body {
        // Audit PRES-15: read as the drawn model reads it (trimmed, any case), so a hand typed "apollo" gets its body too.
        switch SamplerCatalog.kind(forSamplerType: samplerType) {
        case .apollo:
            return Body(intakeAboveBaseMeters: 0.067, intakeInFrontOfBackMeters: 0.05875, size: SIMD3<Float>(0.1105, 0.122, 0.0635), intakeAboveTripodBaseMeters: 0.069)
        case .aerosolSense:
            // The intake is the middle of the top of the sampling head's cap, which stands a little forward of the
            // middle of the depth (task 148, from the owner's photos), as in its drawn model (tested). The head also
            // stands about 3 cm right of centre; the box here stays centred on the intake across.
            return Body(intakeAboveBaseMeters: 0.368, intakeInFrontOfBackMeters: 0.200, size: SIMD3<Float>(0.356, 0.368, 0.330))
        case .oota:
            // The air goes in through the filter in the round opening (the designer's poster). PROVISIONAL: its place,
            // the middle of the front face half way up the body, follows the provisional size, the same point
            // as its drawn model's `intakePoint`, so a camera aim at the filter stands it on its surface and a
            // wall tap puts its back on the wall. Until the assembled unit is measured (docs/OOTA-SAMPLER.md).
            let size = SamplerCatalog.ootaProvisionalSize
            return Body(intakeAboveBaseMeters: size.y / 2, intakeInFrontOfBackMeters: size.z, size: size)
        case .other:
            // A type without measurements: the stored position is where it stands or hangs.
            return Body(intakeAboveBaseMeters: 0, intakeInFrontOfBackMeters: 0, size: nil)
        }
    }

    public static func mounting(forSurfaceNormal normal: SIMD3<Float>) -> Mounting {
        guard SpatialMath.isFinite(normal), simd_length(normal) > 1e-6 else { return .standing }
        return simd_normalize(normal).y >= standingCosine ? .standing : .onBack
    }

    /// The intake of a sampler of `samplerType` resting on the surface at `surfacePoint`.
    public static func intakePosition(surfacePoint: SIMD3<Float>, surfaceNormal: SIMD3<Float>, samplerType: String?) -> SIMD3<Float> {
        guard SpatialMath.isFinite(surfaceNormal), simd_length(surfaceNormal) > 1e-6 else { return surfacePoint }
        let body = body(forSamplerType: samplerType)
        let distance = mounting(forSurfaceNormal: surfaceNormal) == .standing ? body.intakeAboveBaseMeters : body.intakeInFrontOfBackMeters
        return surfacePoint + simd_normalize(surfaceNormal) * distance
    }
}

/// The pole under a sampler that stands above the surface below it. RoomPlan never captures
/// tripods and stands, so this is only an illustration of "on a stand": it is drawn, never stored,
/// never exported.
public struct SamplerStandPole: Equatable, Sendable {
    /// The sampler's base.
    public var top: SIMD3<Float>
    /// Where the pole meets the surface under the sampler.
    public var bottom: SIMD3<Float>
    public var lengthMeters: Float { simd_distance(top, bottom) }
}

public enum SamplerStand {
    /// A smaller gap is a placement a few centimeters off, not a stand.
    public static let minimumGapMeters: Float = 0.05
    /// The ray starts just above the base, so a base resting on a surface still finds that surface.
    private static let probeLiftMeters: Float = 0.001

    /// Nil when the sampler hangs on a wall, rests on a surface, or has nothing under it.
    /// `facingYawRadians` is the turn about world up of the drawn model's front (+Z): with it the
    /// pole meets the tripod thread under the middle of the base; without it, the base under the intake.
    /// `tops`: the drawn furniture tops built with the geometry, as for `surfaceBelow`.
    public static func pole(intake: SIMD3<Float>, samplerType: String?, surfaceNormal: SIMD3<Float>?, geometry: RoomGeometry?, facingYawRadians: Float? = nil, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> SamplerStandPole? {
        // A type with no mount for a tripod never gets a pole, wherever it is stored.
        guard PlacementGuidance.generalGuidance.canStandOnAStand(samplerType) else { return nil }
        guard let geometry, SpatialMath.isFinite(intake) else { return nil }
        if let surfaceNormal, SamplerMount.mounting(forSurfaceNormal: surfaceNormal) == .onBack { return nil }
        let body = SamplerMount.body(forSamplerType: samplerType)
        // Resting on its own feet, is there a gap under it at all?
        let resting = intake - SIMD3<Float>(0, body.intakeAboveBaseMeters, 0)
        guard let gap = surfaceBelow(resting, geometry: geometry, tops: tops), gap.distance > minimumGapMeters else { return nil }
        // On a stand the device sits on its tripod mount, when it has one.
        var base = intake - SIMD3<Float>(0, body.intakeAboveTripodBaseMeters ?? body.intakeAboveBaseMeters, 0)
        if let yaw = facingYawRadians, yaw.isFinite {
            base -= SIMD3<Float>(sin(yaw), 0, cos(yaw)) * body.intakeInFrontOfCenterMeters
        }
        guard let below = surfaceBelow(base, geometry: geometry, tops: tops), below.distance > minimumGapMeters else { return nil }
        return SamplerStandPole(top: base, bottom: below.point)
    }

    /// The first surface straight down from `point`, and how far below it is. Furniture counts by
    /// what the review draws (task b85): a sampler on a mattress stands on the bed, though it is
    /// inside the bed's box, under the top of the headboard. `tops`: the drawn tops built once with
    /// the geometry; left out, only the objects whose box is under the point are prepared.
    public static func surfaceBelow(_ point: SIMD3<Float>, geometry: RoomGeometry, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> (point: SIMD3<Float>, distance: Float, target: RoomModelHitTarget)? {
        let origin = point + SIMD3<Float>(0, probeLiftMeters, 0)
        let down = SIMD3<Float>(0, -1, 0)
        let leaning = geometry.objects.filter { !DrawnFurnitureTops.isUpright($0) }
        let rest = RoomGeometry(source: geometry.source, surfaces: geometry.surfaces, objects: leaning, capturedAt: geometry.capturedAt)
        var best = RoomModelRaycaster.raycast(origin: origin, direction: down, in: rest)
        for object in geometry.objects where DrawnFurnitureTops.isUpright(object) {
            // At the same distance furniture wins over the floor under it, as in the raycaster.
            guard let top = tops.firstTop(of: object, origin: origin, direction: down),
                  top.distance <= best?.distance ?? .greatestFiniteMagnitude else { continue }
            best = top
        }
        guard let best else { return nil }
        return (best.position, best.distance - probeLiftMeters, best.target)
    }
}
