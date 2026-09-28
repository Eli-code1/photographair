import Foundation
import simd

/// A vent's face: its center, the unit normal into the room, two unit axes in the face plane, and the half width
/// and half height along them (zero when not measured, so no face size is invented).
struct AirflowVentFace: Sendable {
    let hvacID: UUID
    let center: SIMD3<Float>
    let normal: SIMD3<Float>
    let axes: (SIMD3<Float>, SIMD3<Float>)
    let halfSize: SIMD2<Float>

    init(_ vent: HVACAnnotation) {
        hvacID = vent.id
        center = vent.transform.position
        let normal = AirflowVents.unit(vent.surfaceNormal?.simd) ?? SIMD3<Float>(0, -1, 0)
        self.normal = normal
        // Width runs along the vent's local X for a RoomPlan style pose. When local X is not in the face plane
        // (a pose that is only a translation), the next local axis that is gives the face its orientation.
        let columns = vent.transform.simdMatrix.columns
        let candidates = [columns.0, columns.1, columns.2, SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(0, 0, 1, 0)]
        let inPlane = candidates.lazy.compactMap { column -> SIMD3<Float>? in
            // An axis mostly along the normal says little about how the face is turned.
            guard let axis = AirflowVents.unit(SIMD3<Float>(column.x, column.y, column.z)), abs(simd_dot(axis, normal)) < 0.9 else { return nil }
            return AirflowVents.unit(axis - simd_dot(axis, normal) * normal)
        }.first
        let first = inPlane ?? SIMD3<Float>(1, 0, 0)
        axes = (first, simd_normalize(simd_cross(normal, first)))
        if let width = Self.length(vent.widthMeters), let height = Self.length(vent.heightMeters) {
            halfSize = SIMD2(width, height) / 2
        } else {
            halfSize = .zero
        }
    }

    var isMeasured: Bool { halfSize.max() > 0 }

    /// A point on the face at (u, v) in units of the half size, scaled in by the seed fraction.
    func point(_ u: Float, _ v: Float) -> SIMD3<Float> {
        center + AirflowConstants.seedFaceFraction * (u * halfSize.x * axes.0 + v * halfSize.y * axes.1)
    }

    /// Half extent of the face rectangle along an in-plane unit direction.
    func support(along direction: SIMD3<Float>) -> Float {
        abs(simd_dot(direction, axes.0)) * halfSize.x + abs(simd_dot(direction, axes.1)) * halfSize.y
    }

    static func length(_ value: Double?) -> Float? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return Float(value)
    }
}
