import Foundation

/// The size of a sampler's "Front" arrow, in meters, lying on the surface under it. `start` is measured from the
/// stored position (the intake) along the front.
public struct SamplerFacingArrowSize: Equatable, Sendable {
    public var shaftWidth: Float
    public var length: Float
    public var outlineWidth: Float
    public var wordHeight: Float
    public var start: Float

    /// Review in 3D: wide enough to read in the framed view of an 8 by 6 m room (at least 0.05 of a stand's height,
    /// about 1.2 m, so at least 6 cm), starting just outside the sampler's footprint so the sampler never hides it.
    public static func inReview(footprint: Float) -> SamplerFacingArrowSize {
        SamplerFacingArrowSize(shaftWidth: 0.10, length: 0.8, outlineWidth: 0.03, wordHeight: 0.16, start: footprint * 0.75 + 0.05)
    }

    /// Task 147: in the camera the arrow is seen from arm's length, so it fits the device: about as long as the device
    /// is wide (15 cm at least, 45 cm at most), a thin border, small letters, starting 2 cm in front of the drawn device.
    /// The room sized arrow was an orange slab filling the screen in front of the owner's Apollo.
    public static func inTheCamera(for description: SamplerModelDescription) -> SamplerFacingArrowSize {
        let footprint = max(description.boundingSize.x, description.boundingSize.z)
        let length = min(max(footprint * 1.2, 0.15), 0.45)
        let shaft = length * 0.22
        let front = SamplerCatalog.boundingBox(of: description.parts).max.z - description.intakePoint.z
        return SamplerFacingArrowSize(shaftWidth: shaft, length: length, outlineWidth: shaft * 0.15,
                                      wordHeight: min(max(length * 0.2, 0.025), 0.06), start: max(front, 0) + 0.02)
    }
}
