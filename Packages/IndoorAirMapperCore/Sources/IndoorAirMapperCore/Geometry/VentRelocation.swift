import Foundation
import simd

/// Move for a vent (spec §25) without letting its size and in-plane rotation disagree.
///
/// A measured size belongs to the measured edge direction. When the vent lands on a surface
/// facing about the same way, the old orientation is carried across by the smallest rotation
/// that turns the old normal onto the new one, and the size is kept. On a different surface (or
/// a hit without a normal) the edge direction is unknown again: the vent gets the convention
/// pose and its size is cleared, so it is measured again.
public struct VentRelocation: Equatable, Sendable {
    public static let maximumNormalChangeDegrees: Float = 15
    public static let movedToDifferentSurfaceMessage = "The vent was moved to a different surface. Measure its size again."

    public var transform: SpatialTransform
    public var surfaceNormal: SIMD3<Float>?
    /// True when a stored width and height must be cleared.
    public var clearsSize: Bool

    /// Nil when `position` is not a valid position.
    public static func relocate(_ hvac: HVACAnnotation, to position: SIMD3<Float>, normal: SIMD3<Float>?) -> VentRelocation? {
        let hasSize = hvac.widthMeters != nil || hvac.heightMeters != nil
        if hasSize, let oldNormal = hvac.surfaceNormal?.simd, let normal,
           SpatialMath.isFinite(oldNormal), SpatialMath.isFinite(normal), simd_length(oldNormal) > 1e-6, simd_length(normal) > 1e-6 {
            let from = simd_normalize(oldNormal), to = simd_normalize(normal)
            if simd_dot(from, to) >= cos(maximumNormalChangeDegrees * .pi / 180) {
                let turn = simd_float4x4(simd_quatf(from: from, to: to))
                var matrix = turn * hvac.transform.simdMatrix
                matrix.columns.3 = SIMD4<Float>(position, 1)
                if let transform = try? SpatialTransform(validating: matrix) {
                    return VentRelocation(transform: transform, surfaceNormal: to, clearsSize: false)
                }
            }
        }
        guard let placement = ManualHVACPlacement.make(position: position, normal: normal) else { return nil }
        return VentRelocation(transform: placement.transform, surfaceNormal: placement.surfaceNormal, clearsSize: hasSize)
    }
}
