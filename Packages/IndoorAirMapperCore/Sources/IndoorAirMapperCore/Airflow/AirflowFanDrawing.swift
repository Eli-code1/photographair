import Foundation

/// How a jet line is drawn (task 50, task 74): strong and full width at the vent, lighter and thinner with distance,
/// gone by the plausible upper throw of its vent (`AirflowStreamline.throwLengthMeters`), because the app cannot
/// know how far a supply's air really goes. A line stopped earlier by a wall or furniture is drawn as far along its
/// fade as it got. Arrow heads sit along the line so the direction reads from anywhere on it, never at its end.
/// Every value is a picture choice; none is a measured property of the air.
public enum AirflowFanDrawing {
    /// Opacity at the vent and at the far end of the fade.
    public static let startOpacity: Float = 1
    public static let endOpacity: Float = 0.1
    /// Width at the far end of the fade, as a share of the width at the vent.
    public static let endWidthShare: Float = 0.5
    /// The fade is drawn in this many even steps along the line, one material each.
    public static let fadeSteps = 6
    /// Arrow heads sit every `arrowHeadSpacingMeters` from `firstArrowHeadMeters`, within this share of the line.
    public static let arrowHeadEndShare: Float = 0.9
    public static let firstArrowHeadMeters: Float = 0.25
    public static let arrowHeadSpacingMeters: Float = 1.0

    /// Where along the fade a point `distance` meters from the vent lies: 0 at the vent, 1 at `throwLength` and
    /// beyond. A line without a known throw length (an older file) fades over its own length.
    public static func share(atMeters distance: Float, throwLength: Float) -> Float {
        guard throwLength > 0 else { return 1 }
        return min(max(distance / throwLength, 0), 1)
    }

    /// Opacity at `share` (0 at the vent, 1 at the end of the fade), falling evenly.
    public static func opacity(atShare share: Float) -> Float {
        let clamped = min(max(share, 0), 1)
        return startOpacity + (endOpacity - startOpacity) * clamped
    }

    /// Width at `share`, as a share of the width at the vent, falling evenly to `endWidthShare`.
    public static func widthShare(atShare share: Float) -> Float {
        let clamped = min(max(share, 0), 1)
        return 1 + (endWidthShare - 1) * clamped
    }

    /// Which fade step a point at `share` of the fade is drawn with.
    public static func step(atShare share: Float) -> Int {
        min(max(Int(share * Float(fadeSteps)), 0), fadeSteps - 1)
    }

    /// The share at the middle of a step.
    public static func share(ofStep step: Int) -> Float {
        (Float(step) + 0.5) / Float(fadeSteps)
    }

    /// The opacity of each step: the fade's value at the middle of the step.
    public static var stepOpacities: [Float] {
        (0..<fadeSteps).map { opacity(atShare: share(ofStep: $0)) }
    }

    /// Distances from the vent along a line of `lineLength` meters where arrow heads sit: every
    /// `arrowHeadSpacingMeters` from `firstArrowHeadMeters`, within the first `arrowHeadEndShare` of the line. A
    /// short line gets one head there. None at the end: the line claims no end.
    public static func arrowHeadDistances(lineLength: Float) -> [Float] {
        let limit = lineLength * arrowHeadEndShare
        guard limit > 0 else { return [] }
        guard firstArrowHeadMeters <= limit else { return [limit] }
        return Array(stride(from: firstArrowHeadMeters, through: limit, by: arrowHeadSpacingMeters))
    }
}
