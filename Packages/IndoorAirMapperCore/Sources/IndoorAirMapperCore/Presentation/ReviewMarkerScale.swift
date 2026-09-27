import Foundation

/// How much to scale a marker's label and head so it keeps a readable size on screen at any zoom.
/// Only child entities are scaled, never the marker root, so the stored position is untouched (spec §176).
public enum ReviewMarkerScale {
    /// Text height of a label at scale 1 (the default in the app's label builder).
    public static let designTextHeightMeters: Float = 0.09
    /// Roughly body-text size on an iPad.
    public static let targetTextHeightPoints: Float = 15
    /// Very close or very far, markers are allowed to shrink or grow a little instead of exploding.
    public static let range: ClosedRange<Float> = 0.5...12

    public static func scale(distanceMeters: Float, viewportHeightPoints: Float, verticalFOVRadians: Float) -> Float {
        guard distanceMeters.isFinite, distanceMeters > 0, viewportHeightPoints.isFinite, viewportHeightPoints > 0,
              verticalFOVRadians.isFinite, verticalFOVRadians > 0, verticalFOVRadians < .pi else { return 1 }
        let metersPerPoint = 2 * distanceMeters * tan(verticalFOVRadians / 2) / viewportHeightPoints
        let scale = targetTextHeightPoints * metersPerPoint / designTextHeightMeters
        return min(max(scale, range.lowerBound), range.upperBound)
    }
}
