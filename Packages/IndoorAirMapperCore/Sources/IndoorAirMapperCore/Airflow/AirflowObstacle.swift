import simd

/// A large piece of furniture that air goes around rather than through (spec §65). Only its solid parts block,
/// as `AirflowConstants.obstacleShapeByCategory` describes them, each an axis aligned box in the object's frame.
struct AirflowObstacle: Sendable {
    private let localToWorld: simd_float4x4
    private let worldToLocal: simd_float4x4
    private let parts: [AirflowBox]
    /// A closed body blocks with its whole box, so what lies right behind it is hidden from a vent.
    let isClosedBody: Bool

    init?(_ object: RoomObject) {
        let size = simd_abs(object.dimensions.simd)
        guard SpatialMath.isFinite(size), size.max() >= AirflowConstants.obstacleMinimumSizeMeters else { return nil }
        let matrix = object.transform.simdMatrix
        // A singular transform has no inside to test. RoomPlan poses are rigid, so this only rejects corrupt data.
        guard abs(matrix.determinant) > AirflowConstants.degenerateLength else { return nil }
        localToWorld = matrix
        worldToLocal = matrix.inverse
        let shape = AirflowConstants.obstacleShapeByCategory[object.category] ?? .closedBody
        isClosedBody = shape == .closedBody
        parts = Self.parts(of: shape, size: size)
    }

    /// RoomPlan object poses keep local +Y up, so a top is at the box's local maximum Y. Which side of a chair its
    /// back is on is not reported; the back panel is taken at local -Z.
    private static func parts(of shape: AirflowObstacleShape, size: SIMD3<Float>) -> [AirflowBox] {
        let half = size / 2
        let slab = min(AirflowConstants.furnitureSlabThicknessMeters, size.y)
        switch shape {
        case .closedBody:
            return [AirflowBox(minimum: -half, maximum: half)]
        case .topOnLegs:
            return [AirflowBox(minimum: SIMD3(-half.x, half.y - slab, -half.z), maximum: half)]
        case .seatAndBackOnLegs:
            let seatTop = -half.y + AirflowConstants.chairSeatHeightFraction * size.y + slab / 2
            let back = min(AirflowConstants.furnitureSlabThicknessMeters, size.z)
            return [
                AirflowBox(minimum: SIMD3(-half.x, seatTop - slab, -half.z), maximum: SIMD3(half.x, seatTop, half.z)),
                AirflowBox(minimum: SIMD3(-half.x, seatTop - slab, -half.z), maximum: SIMD3(half.x, half.y, -half.z + back)),
            ]
        }
    }

    func contains(_ point: SIMD3<Float>, tolerance: Float = 0) -> Bool {
        let local = local(point)
        return parts.contains { $0.contains(local, tolerance: tolerance) }
    }

    /// True when a solid part lies over `point`: seen from above it is within the part, below the part's top.
    func covers(_ point: SIMD3<Float>) -> Bool {
        let local = local(point)
        return parts.contains { part in
            local.y < part.maximum.y && local.x >= part.minimum.x && local.x <= part.maximum.x && local.z >= part.minimum.z && local.z <= part.maximum.z
        }
    }

    /// The underside of the solid part over `point`, seen from above: its center at the underside's height, its
    /// two horizontal axes, and its half extents along them. Nil when nothing of this object lies over `point`.
    func underside(over point: SIMD3<Float>) -> AirflowCoverUnderside? {
        let local = local(point)
        let over = parts.filter { part in
            local.y < part.maximum.y && local.x >= part.minimum.x && local.x <= part.maximum.x && local.z >= part.minimum.z && local.z <= part.maximum.z
        }
        // The part the air met: the lowest one whose underside is above the point.
        guard let part = over.filter({ $0.minimum.y >= local.y - AirflowConstants.coverUndersideToleranceMeters }).min(by: { $0.minimum.y < $1.minimum.y }) ?? over.first
        else { return nil }
        let middle = (part.minimum + part.maximum) / 2
        let center = localToWorld * SIMD4<Float>(middle.x, part.minimum.y, middle.z, 1)
        // RoomPlan object poses keep local +Y up, so local X and Z are horizontal in the world.
        func horizontal(_ column: SIMD4<Float>) -> SIMD3<Float> { simd_normalize(SIMD3(column.x, 0, column.z)) }
        return AirflowCoverUnderside(
            center: SIMD3(center.x, center.y, center.z),
            axes: (horizontal(localToWorld.columns.0), horizontal(localToWorld.columns.2)),
            half: SIMD2((part.maximum.x - part.minimum.x) / 2, (part.maximum.z - part.minimum.z) / 2)
        )
    }

    /// Distance seen from above from `point` to this object's box; zero inside it.
    func distanceFromAbove(to point: SIMD3<Float>) -> Float {
        let local = local(point)
        let half = parts.reduce(SIMD2<Float>(repeating: 0)) { SIMD2(max($0.x, $1.maximum.x), max($0.y, $1.maximum.z)) }
        let outside = SIMD2(max(0, abs(local.x) - half.x), max(0, abs(local.z) - half.y))
        return simd_length(outside)
    }

    /// Fraction along a->b where the segment first enters a solid part, and the world normal of the face it enters through.
    func entry(from a: SIMD3<Float>, to b: SIMD3<Float>) -> (parameter: Float, normal: SIMD3<Float>)? {
        let localA = local(a)
        let localB = local(b)
        guard let entry = parts.compactMap({ $0.entry(from: localA, to: localB) }).min(by: { $0.parameter < $1.parameter }) else { return nil }
        // RoomPlan poses are rigid, so turning the local face normal by the pose gives the world face normal.
        let world = localToWorld * SIMD4<Float>(entry.normal, 0)
        return (entry.parameter, SIMD3<Float>(world.x, world.y, world.z))
    }

    private func local(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let result = worldToLocal * SIMD4<Float>(point, 1)
        return SIMD3<Float>(result.x, result.y, result.z)
    }
}

/// See `AirflowObstacle.underside(over:)`.
struct AirflowCoverUnderside: Sendable {
    let center: SIMD3<Float>
    let axes: (SIMD3<Float>, SIMD3<Float>)
    let half: SIMD2<Float>
}
