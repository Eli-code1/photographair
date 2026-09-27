import Foundation
import simd

/// The stored pose of a vent placed by hand in AR (spec §36, §40).
///
/// With a measured surface normal the vent gets the plane-aligned pose that every HVAC
/// annotation uses (rectangle in local XY, normal local Z). Without one it gets a
/// translation-only pose and no normal: an orientation that was not measured is never invented.
public struct ManualHVACPlacement: Equatable, Sendable {
    public static let normalNotMeasuredNote = "Surface direction could not be measured."
    /// Without the three-corner size step, the in-plane rotation of the pose is a convention of
    /// `planeAligned`, not an observation.
    public static let sizeNotMeasuredNote = "Size not measured. The direction of the vent's edges is not recorded."

    public var transform: SpatialTransform
    public var surfaceNormal: SIMD3<Float>?

    /// Nil when the position itself is not a valid position.
    public static func make(position: SIMD3<Float>, normal: SIMD3<Float>?) -> ManualHVACPlacement? {
        if let normal, let aligned = try? SpatialTransform.planeAligned(center: position, normal: normal) {
            return ManualHVACPlacement(transform: aligned, surfaceNormal: simd_normalize(normal))
        }
        guard let translated = try? SpatialTransform(translation: position) else { return nil }
        return ManualHVACPlacement(transform: translated, surfaceNormal: nil)
    }
}
