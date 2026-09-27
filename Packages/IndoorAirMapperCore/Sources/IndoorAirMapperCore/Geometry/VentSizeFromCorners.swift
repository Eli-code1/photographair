import Foundation
import simd

public struct VentSize: Equatable, Sendable {
    public var widthMeters: Double
    public var heightMeters: Double
}

/// Width and height of a vent from two opposite corners placed by raycast (spec §38).
///
/// The corner-to-corner vector is projected onto the local X and Y axes of the vent plane (a
/// transform from `SpatialTransform.planeAligned`, rectangle in local XY, normal local Z). Width
/// is the extent along local X, height along local Y. The part of the vector along the normal
/// (one corner hit a little proud of the surface) is ignored. This assumes the vent's edges run
/// along the plane's local axes: on a wall that means level and plumb, which is how vents are
/// installed; on a ceiling the in-plane axes are a fixed convention (see `planeAligned`), so a
/// ceiling vent turned against world Z is measured larger than it is. Users can correct the
/// values in the form (spec §38 "Allow manual correction").
public enum VentSizeFromCorners {
    /// A side shorter than this is not a measured rectangle: the two corners were placed on
    /// one line across the vent, or on the same spot.
    public static let minimumSideMeters: Float = 0.01

    public static func size(cornerA: SIMD3<Float>, cornerB: SIMD3<Float>, plane: SpatialTransform) -> VentSize? {
        guard SpatialMath.isFinite(cornerA), SpatialMath.isFinite(cornerB) else { return nil }
        let matrix = plane.simdMatrix
        let localX = SIMD3<Float>(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z)
        let localY = SIMD3<Float>(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z)
        guard simd_length(localX) > 1e-6, simd_length(localY) > 1e-6 else { return nil }
        let diagonal = cornerB - cornerA
        let width = abs(simd_dot(diagonal, simd_normalize(localX)))
        let height = abs(simd_dot(diagonal, simd_normalize(localY)))
        guard width.isFinite, height.isFinite, width >= minimumSideMeters, height >= minimumSideMeters else { return nil }
        return VentSize(widthMeters: Double(width), heightMeters: Double(height))
    }
}
