import Foundation

/// One line of the guidance before a scan, with the SF Symbol drawn in front of it.
public struct ScanGuidanceLine: Equatable, Sendable {
    public var text: String
    public var symbolName: String
}

/// Design batch B, point 3 (review D, rank 15): the guidance before a scan in three short lines
/// with symbols. The hints that come during the scan when something is missing (walls, floor,
/// look up) say the rest when it matters; no standing hint stays on the camera picture.
public enum ScanGuidanceText {
    public static let title = "Scan the room"

    public static let lines: [ScanGuidanceLine] = [
        ScanGuidanceLine(text: "Walk around the room and point at every wall and the floor.", symbolName: "figure.walk"),
        // Vents are often on the ceiling (a tester: the ceiling was missed).
        ScanGuidanceLine(text: "Look up at the ceiling once, where the vents are.", symbolName: "arrow.up.circle"),
        ScanGuidanceLine(text: "Move slowly.", symbolName: "tortoise"),
    ]
}
