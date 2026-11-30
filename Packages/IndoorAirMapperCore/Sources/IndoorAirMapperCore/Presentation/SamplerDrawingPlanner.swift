import Foundation
import simd

/// What a sampler model stands on when it is drawn.
public struct SamplerSupport: Equatable, Sendable {
    /// "floor", or the detected object's display name, for example "Table".
    public var name: String
    public var topY: Float
}

/// Where and which way a true-scale sampler model is drawn. An illustration only: the stored
/// transform never changes (spec §24, §176).
public struct SamplerDrawingPlan: Equatable, Sendable {
    public enum Stance: Equatable, Sendable {
        /// Base on the surface below, whatever the stored height says.
        case standingOnSurface
        /// Intake at the stored position, well above the surface: it stands on a tripod.
        case onStand
        /// No surface below (outside the room model): intake at the stored position.
        case free
        /// A type that cannot go on a tripod (an AerosolSense), stored well above the surface below,
        /// for example by an earlier build: drawn at its stored position without a pole.
        case aboveSurface
        /// Hung on a wall (review of task 105): saved facing out of a wall or another steep surface
        /// that is right behind its back. Drawn with its back against it, no stand and no pole, for
        /// every type. `support` names what it hangs on.
        case onWall
    }

    public var stance: Stance
    public var support: SamplerSupport?
    public var storedPosition: SIMD3<Float>
    /// The air intake as drawn, world coordinates. Its height can differ from the stored one; on a wall
    /// it also moves along the wall's normal, at most `wallSearchMeters`, so its back touches the wall.
    public var drawnIntake: SIMD3<Float>
    public var drawnBaseY: Float
    /// Radians about world +Y that turn the model's front (+Z) to the way it faces.
    /// Heights above the room's floor, nil without a room model: where the sampler was marked, and
    /// where its air intake is drawn (the surface plus the device's intake height when it stands
    /// on a surface, the marked position when it stands on a tripod).
    public var markedHeightMeters: Float?
    public var drawnIntakeHeightMeters: Float?
    public var yawRadians: Float
    /// False when the stored orientation says nothing: the model is then shown facing the room.
    public var facingIsSet: Bool

    public var drawsStand: Bool { stance == .onStand }
    /// Drawn intake height minus stored height. Positive when drawn higher than marked.
    public var raiseMeters: Float { drawnIntake.y - storedPosition.y }
    /// Drawn intake minus stored position, world coordinates: the raise, and on a wall the step onto it.
    public var drawnOffset: SIMD3<Float> { drawnIntake - storedPosition }
}

public enum SamplerDrawingPlanner {
    /// A base closer than this to the surface below (or under it) is drawn standing on it.
    public static let standClearanceMeters: Float = 0.05
    /// Live AR places a sampler on the surface it stands on, a few centimeters off either way, so a
    /// surface this far above the mark still counts as the one it stands on.
    public static let supportSearchMeters: Float = 0.10
    /// A drawn position that differs from the stored one by more than this is explained in the inspector.
    public static let noticeableShiftMeters: Float = 0.05
    /// A wall at most this far behind the back of a sampler saved facing out of it is the wall it hangs on.
    public static let wallSearchMeters: Float = 0.10

    /// Nil for sampler types without a model; those keep the generic marker at the stored position.
    /// Audit H12: `tops` are the drawn tops placing uses (the review builds them once); left out, each object under the
    /// sampler is prepared here, with the same answers.
    public static func plan(for sampler: SamplerAnnotation, geometry: RoomGeometry?, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> SamplerDrawingPlan? {
        guard let description = SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: sampler.samplerType)) else { return nil }
        let stored = sampler.transform.position
        let intakeAboveBase = description.intakePoint.y
        var support = self.support(below: stored, geometry: geometry, tops: tops)

        var stance = SamplerDrawingPlan.Stance.free
        var baseY = stored.y - intakeAboveBase
        if let support {
            if baseY < support.topY + standClearanceMeters {
                stance = .standingOnSurface
                baseY = support.topY
            } else {
                stance = PlacementGuidance.generalGuidance.canStandOnAStand(sampler.samplerType) ? .onStand : .aboveSurface
            }
        }
        // Review of task 105: one that doesn't stand on the surface below and faces out of a wall right
        // behind it hangs on that wall, whatever its type: no tripod, no pole, its back on the wall.
        var shift = SIMD3<Float>.zero
        if stance != .standingOnSurface, let geometry, let wall = wallBehind(sampler, description: description, geometry: geometry) {
            stance = .onWall
            support = SamplerSupport(name: wall.name, topY: baseY)
            shift = wall.shift
        }
        // On a stand the intake stays where it was marked and the device is drawn on its tripod
        // mount, so its base is the bottom of the mount.
        var intakeY = baseY + intakeAboveBase
        if stance == .onStand, let tripod = SamplerCatalog.description(for: description.kind, onTripod: true) {
            intakeY = stored.y
            baseY = stored.y - tripod.intakePoint.y
        }
        let facing = self.facing(of: sampler, geometry: geometry)
        return SamplerDrawingPlan(
            stance: stance,
            support: support,
            storedPosition: stored,
            drawnIntake: SIMD3(stored.x, intakeY, stored.z) + shift,
            drawnBaseY: baseY,
            markedHeightMeters: geometry?.floorY.map { stored.y - $0 },
            drawnIntakeHeightMeters: geometry?.floorY.map { intakeY - $0 },
            yawRadians: facing.yaw,
            facingIsSet: facing.isSet
        )
    }

    /// The wall (or other steep surface, or the side of furniture) a sampler hangs on: it was saved facing
    /// out of a steep surface (`SamplerMount.Mounting.onBack`), and straight behind it, along that facing,
    /// a surface is at most `wallSearchMeters` beyond the back of its drawn model. `shift` moves the drawn
    /// model along the facing so its back touches that surface. A sampler aimed at from the front in the
    /// middle of the room also has a sideways facing, but nothing is behind it.
    static func wallBehind(_ sampler: SamplerAnnotation, description: SamplerModelDescription, geometry: RoomGeometry) -> (name: String, shift: SIMD3<Float>)? {
        guard let normal = sampler.surfaceNormal?.simd, SpatialMath.isFinite(normal),
              SamplerMount.mounting(forSurfaceNormal: normal) == .onBack else { return nil }
        let flat = SIMD3<Float>(normal.x, 0, normal.z)
        guard simd_length(flat) > 1e-4 else { return nil }
        let out = simd_normalize(flat)
        let stored = sampler.transform.position
        // From the intake to the back of the drawn model, along its front.
        let back = description.intakePoint.z - SamplerCatalog.boundingBox(of: description.parts).min.z
        guard back.isFinite, let hit = RoomModelRaycaster.raycast(origin: stored, direction: -out, in: geometry) else { return nil }
        let gap = hit.distance - back
        guard gap <= wallSearchMeters else { return nil }
        let name: String
        switch hit.target {
        case .surface(let kind, _) where kind != .floor: name = kind.rawValue
        case .object(let category, _, .side): name = RoomObjectPresentation.forCategory(category).displayName.lowercased()
        default: return nil
        }
        return (name, -out * gap)
    }

    /// The highest floor or object top straight below `point`, or at most `supportSearchMeters`
    /// above it (marked a little under a table top). A surface further above is not a support.
    /// Audit H12: furniture counts by what the review draws (task b85), as placing does: a sampler on a sofa's seat
    /// stands on the seat, not on the top of the sofa's box (its back), one on a mattress on the bed, not under the
    /// headboard's height. An object leaning too far to have drawn tops counts by its box, as before.
    public static func support(below point: SIMD3<Float>, geometry: RoomGeometry?, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> SamplerSupport? {
        guard let geometry, point.x.isFinite, point.y.isFinite, point.z.isFinite else { return nil }
        var best: SamplerSupport?
        if let floorY = geometry.floorY, let low = geometry.boundsMin, let high = geometry.boundsMax,
           point.x >= low.x, point.x <= high.x, point.z >= low.z, point.z <= high.z, floorY <= point.y + supportSearchMeters {
            best = SamplerSupport(name: "floor", topY: floorY)
        }
        for object in geometry.objects {
            let size = object.dimensions.simd
            guard size.min() > 0.001 else { continue }
            let matrix = object.transform.simdMatrix
            let local = simd_mul(matrix.inverse, SIMD4(point, 1))
            guard abs(local.x) <= size.x / 2, abs(local.z) <= size.z / 2 else { continue }
            var top = simd_mul(matrix, SIMD4(0, size.y / 2, 0, 1)).y
            if DrawnFurnitureTops.isUpright(object) {
                let origin = point + SIMD3<Float>(0, supportSearchMeters, 0)
                guard let drawn = tops.firstTop(of: object, origin: origin, direction: SIMD3(0, -1, 0)) else { continue }
                top = drawn.position.y
            }
            if top <= point.y + supportSearchMeters, top > (best?.topY ?? -.infinity) {
                best = SamplerSupport(name: RoomObjectPresentation.forCategory(object.category).displayName, topY: top)
            }
        }
        return best
    }

    /// The stored orientation wins once it says anything, so a turn made by the user sticks. An
    /// untouched (identity) orientation falls back to the surface normal of a steep surface (`intakeFacingYaw`), then to
    /// facing the middle of the room.
    public static func facing(of sampler: SamplerAnnotation, geometry: RoomGeometry?) -> (yaw: Float, isSet: Bool) {
        let matrix = sampler.transform.simdMatrix
        let identity = matrix_identity_float4x4
        let rotationIsSet = (0..<3).contains { column in
            simd_length(SIMD3(matrix[column].x, matrix[column].y, matrix[column].z) - SIMD3(identity[column].x, identity[column].y, identity[column].z)) > 1e-4
        }
        let forward = SIMD3<Float>(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z)
        // The provenance's facing source is the explicit flag: with it, even an untouched rotation
        // (a facing of exactly 0 radians) is a chosen facing.
        if rotationIsSet || sampler.provenance.facing != nil, let yaw = horizontalYaw(forward) { return (yaw, true) }
        // Task 147's review: the surface normal by the same rule the camera stores a facing with.
        if let normal = sampler.surfaceNormal?.simd, let yaw = intakeFacingYaw(surfaceNormal: normal) { return (yaw, true) }
        if let low = geometry?.boundsMin, let high = geometry?.boundsMax,
           let yaw = horizontalYaw((low + high) / 2 - sampler.transform.position) {
            return (yaw, false)
        }
        return (0, false)
    }

    /// For a turn control: the stored transform facing `facingYawRadians` about world up, position
    /// unchanged. A yaw of exactly zero equals the untouched orientation; it reads as set only when
    /// the provenance has a `facing` source, so set that whenever the facing was chosen.
    public static func transform(for sampler: SamplerAnnotation, facingYawRadians: Float) throws -> SpatialTransform {
        guard facingYawRadians.isFinite else { throw SpatialTransformError.nonFiniteElement(index: 0) }
        var matrix = simd_float4x4(simd_quatf(angle: facingYawRadians, axis: SIMD3(0, 1, 0)))
        matrix.columns.3 = SIMD4(sampler.transform.position, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// Audit REV-4: a turn by `radians` of a standing sampler, from the facing it is drawn with. A sampler whose facing
    /// is not set is drawn facing the room; turned from its stored, untouched rotation it would jump the moment the
    /// fingers lift. Task 147: always about up, to an upright pose. The drawing is always upright, and a turn about the
    /// surface normal (`AnnotationRotation.rotatedSampler`) did nothing to a sampler aimed at on its grille, whose
    /// front is that normal, and spun one stored with the raycast's own rotation by a quarter turn at the first step.
    public static func turned(_ sampler: SamplerAnnotation, geometry: RoomGeometry?, radians: Float) throws -> SpatialTransform {
        try transform(for: sampler, facingYawRadians: facing(of: sampler, geometry: geometry).yaw + radians)
    }

    // MARK: Inspector text

    /// One quiet line when the model is drawn more than 5 cm from where it was marked.
    /// The inspector's line for a sampler that cannot go on a tripod but is stored above the surface.
    public static let aboveSurfaceNote = "Saved floating above the surface. An AerosolSense stands on a surface, so set it down with Move."

    public static func note(for plan: SamplerDrawingPlan, locale: Locale = .current) -> String? {
        if plan.stance == .aboveSurface { return aboveSurfaceNote }
        guard plan.stance == .standingOnSurface, let support = plan.support, abs(plan.raiseMeters) > noticeableShiftMeters else { return nil }
        let amount = LocalizedNumberParser.formatMeters(Double(abs(plan.raiseMeters)), locale: locale)
        return "Shown standing on the \(support.name). Marked \(amount) \(plan.raiseMeters > 0 ? "lower" : "higher")."
    }

    /// Task b108: the intake height as drawn is the inspector's one "Intake height" row
    /// (`ReviewInspectorFormatter.samplerRows`). What stays here is the facing note, which the person
    /// can act on: Move turns the sampler.
    public static func rows(for plan: SamplerDrawingPlan, locale: Locale = .current) -> [ReviewInspectorRow] {
        var rows: [ReviewInspectorRow] = []
        if !plan.facingIsSet {
            rows.append(ReviewInspectorRow(label: "Facing", value: "not set, shown facing the room"))
        }
        return rows
    }

    /// A normal whose level part is shorter than this (about 6 degrees from straight up or down) says nothing about a
    /// way to face: it is the iPad's noise.
    public static let smallestLevelPartOfAFacing: Float = 0.1

    /// Task 147's review: the one rule for the way a sampler's intake faces from the surface it was aimed at, read by
    /// the drawing (`facing(of:)`) and by what the camera stores (`SamplerAimPose`), so they always agree. Only a
    /// steep surface (`SamplerMount.Mounting.onBack`: an Apollo's grille, an OOTA's filter, a wall) gives a facing,
    /// along its normal's level part, and only when that part is not noise. A top that leans a little, or the underside
    /// of a shelf, gives none.
    public static func intakeFacingYaw(surfaceNormal: SIMD3<Float>) -> Float? {
        guard SpatialMath.isFinite(surfaceNormal), simd_length(surfaceNormal) > 1e-6,
              SamplerMount.mounting(forSurfaceNormal: surfaceNormal) == .onBack else { return nil }
        let unit = simd_normalize(surfaceNormal)
        let level = SIMD2<Float>(unit.x, unit.z)
        guard simd_length(level) >= smallestLevelPartOfAFacing else { return nil }
        return atan2(level.x, level.y)
    }

    private static func horizontalYaw(_ direction: SIMD3<Float>) -> Float? {
        let horizontal = SIMD2<Float>(direction.x, direction.z)
        let length = simd_length(horizontal)
        guard length.isFinite, length >= 0.1 else { return nil }
        return atan2(horizontal.x, horizontal.y)
    }
}
