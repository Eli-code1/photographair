import Foundation

/// Design batch A, point 4 (review D, change 22). The owner: "if something is overlayed and tapped
/// as a vent during the initial process it should be labeled as such ... and there should be an
/// easier way to classify the vent." A tap on an outline during the scan marks it (tasks 58 and
/// 66) and shows a small chooser over the camera picture near the outline: the same three tiles as
/// the type question, and a close X. The scan keeps running underneath; a tile stores the answer
/// with the mark (hvac-scan-marks.json) and the chooser goes. Plain rules, no sheet, no model.
public enum ScanTypeChooserRule {
    public static let tiles = VentAirAnswer.asked
    public static let closeLabel = "Close"
    /// One tile, square, at least the 44 pt hit area of Apple's guidelines.
    public static let tileSide: Float = 76
    public static let spacing: Float = 8
    public static let padding: Float = 10
    /// The close X sits beside the tiles in the same row.
    public static let closeSide: Float = 44
    public static var width: Float { padding * 2 + tileSide * Float(tiles.count) + spacing * Float(tiles.count) + closeSide }
    public static var height: Float { padding * 2 + tileSide }
    /// Between the outline and the chooser.
    public static let gap: Float = 12

    /// After a tap inside an outline: the chooser opens for an outline the tap marked (one
    /// chooser at a time), and closes when the tap took the mark of its own outline back.
    public static func afterTap(on candidateID: UUID, isMarkedNow: Bool, open: UUID?) -> UUID? {
        if isMarkedNow { return candidateID }
        return open == candidateID ? nil : open
    }

    /// The chooser goes when its outline is no longer drawn (dismissed with its X, or out of view).
    public static func stillOpen(_ open: UUID?, shown: [UUID]) -> UUID? {
        guard let open, shown.contains(open) else { return nil }
        return open
    }

    /// The center of the chooser: under the outline when it fits there, else above it, moved
    /// sideways and up or down so the whole chooser stays inside `safe`.
    public static func center(outlineMinimum: SIMD2<Float>, outlineMaximum: SIMD2<Float>, in safe: VentHighlightBadgeLayout.ScreenRect) -> SIMD2<Float> {
        let half = SIMD2<Float>(width / 2, height / 2)
        var x = (outlineMinimum.x + outlineMaximum.x) / 2
        var y = outlineMaximum.y + gap + half.y
        if y + half.y > safe.maximum.y {
            y = outlineMinimum.y - gap - half.y
        }
        x = clamp(x, safe.minimum.x + half.x, safe.maximum.x - half.x)
        y = clamp(y, safe.minimum.y + half.y, safe.maximum.y - half.y)
        return SIMD2(x, y)
    }

    private static func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        high < low ? (low + high) / 2 : min(max(value, low), high)
    }
}
