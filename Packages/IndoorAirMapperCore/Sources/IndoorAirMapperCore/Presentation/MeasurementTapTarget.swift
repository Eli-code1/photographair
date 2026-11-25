import Foundation
import simd

/// Audit PIPE-5: the tap target of a measurement is a thin box along its line, centered between its ends. The box
/// that had the two ends as opposite corners filled the room for a slanted measurement and swallowed taps on the
/// samplers and vents inside it.
public enum MeasurementTapTarget {
    public static let thicknessMeters: Float = 0.08

    /// The box's sides (its local Y along the line) and its turn, for a box centered at the middle of the two ends.
    public static func box(from a: SIMD3<Float>, to b: SIMD3<Float>) -> (size: SIMD3<Float>, rotation: simd_quatf) {
        let line = b - a
        let length = simd_length(line)
        guard length.isFinite, length > 1e-6 else {
            return (SIMD3(repeating: thicknessMeters), simd_quatf(angle: 0, axis: SIMD3(0, 1, 0)))
        }
        let rotation = simd_quatf(from: SIMD3(0, 1, 0), to: line / length)
        return (SIMD3(thicknessMeters, max(length, thicknessMeters), thicknessMeters), rotation)
    }
}
