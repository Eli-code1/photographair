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

/// The owner: a note not to photograph people and other things that should not be captured. It
/// stands above Start, stays as a quiet line during the scan, and stands on the camera screen.
/// There is nothing to dismiss and no countdown.
///
/// Its kind is `shouldKnow`: going on is fine, and the user wants to know before they do. It is not
/// `mustAct`, since nothing stops them and a warning would frighten; it is not `information`, since
/// that would tuck it away as a detail.
public enum ScanPrivacyNote {
    public static let text = "Keep people out of view, and anything with someone's information, like papers, screens and badges: the iPad saves pictures as you scan."

    /// The note says the iPad saves pictures. A scan saves a camera picture every 2 seconds while
    /// the first switch is on, and pictures of what may be a vent while the search is on.
    public static func appliesToScan(savesScanPictures: Bool, searchesForVents: Bool) -> Bool {
        savesScanPictures || searchesForVents
    }
}
