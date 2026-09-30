import Foundation

/// How a fan line is drawn (task 50): it fades out along its length instead of ending in an arrow head, because the
/// app cannot know how far a supply's air really goes. Arrow heads show the direction along its first third only.
/// Every value is a picture choice; none is a measured property of the air.
public enum AirflowFanDrawing {
    /// Opacity at the vent and at the far end of a line.
    public static let startOpacity: Float = 1
    public static let endOpacity: Float = 0.1
    /// The fade is drawn in this many even steps along the line, one material each.
    public static let fadeSteps = 4
    /// Arrow heads lie within this share of a line from its vent.
    public static let arrowHeadShare: Float = 1.0 / 3
    public static let firstArrowHeadMeters: Float = 0.25
    public static let arrowHeadSpacingMeters: Float = 0.5

    /// Opacity at `share` (0 at the vent, 1 at the end) of the line, falling evenly.
    public static func opacity(atShare share: Float) -> Float {
        let clamped = min(max(share, 0), 1)
        return startOpacity + (endOpacity - startOpacity) * clamped
    }

    /// Which fade step a point at `share` of the line is drawn with.
    public static func step(atShare share: Float) -> Int {
        min(max(Int(share * Float(fadeSteps)), 0), fadeSteps - 1)
    }

    /// The opacity of each step: the fade's value at the middle of the step.
    public static var stepOpacities: [Float] {
        (0..<fadeSteps).map { opacity(atShare: (Float($0) + 0.5) / Float(fadeSteps)) }
    }

    /// Distances from the vent along a line of `lineLength` meters where arrow heads sit: every
    /// `arrowHeadSpacingMeters` from `firstArrowHeadMeters`, within the first third. A short line gets one head at
    /// its third. None at the end.
    public static func arrowHeadDistances(lineLength: Float) -> [Float] {
        let limit = lineLength * arrowHeadShare
        guard limit > 0 else { return [] }
        guard firstArrowHeadMeters <= limit else { return [limit] }
        return Array(stride(from: firstArrowHeadMeters, through: limit, by: arrowHeadSpacingMeters))
    }
}
