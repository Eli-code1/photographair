import Foundation

extension HVACCandidate {
    /// The pose a confirmed candidate is saved with: the running-mean center, the observed plane
    /// normal as local Z (the Room geometry convention), and the measured width direction as
    /// local X. A candidate without a width direction (an older file) is posed by the
    /// convention of `planeAligned`. The confirm sheet frames its direction dial with the same
    /// pose, so the dial shows the same sides before and after saving.
    public func confirmedTransform() throws -> SpatialTransform {
        try SpatialTransform.planeAligned(center: center.simd, normal: normal.simd, widthDirection: widthDirection?.simd)
    }
}
