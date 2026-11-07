import Foundation

/// Task b85: the words of Settings > Diagnostics for the vents moved into their rooms. Diagnostics is where
/// the facts of how vents were placed may be read; no other screen says a vent was moved.
public enum VentMoveText {
    public static let sectionTitle = "Vents moved into the room"
    public static let totalLabel = "Moved in"
    public static let farLabel = "More than 0.5 m"
    /// Fix round 1: found outside but left, since the walls of the scan don't close.
    public static let notMovedLabel = "Left where saved"
    public static let footer = "A vent saved outside the room model is put on its wall, ceiling, or floor. Where the scan's walls don't close, it's left where it was saved. Each case is in the export (vent-moves.json)."

    /// Where the vent was being saved when it was found outside.
    public static func sourceName(_ source: VentMoveSource) -> String {
        switch source {
        case .cameraPlacement: return "Placed with the camera"
        case .cameraMove: return "Moved with the camera"
        case .turned: return "Turned"
        case .edited: return "Changed in a form"
        case .scanOutlineKept: return "Outline tapped during the scan"
        case .scanCandidateKept: return "Found by the app and kept"
        case .reviewPlacement: return "Placed in Review in 3D"
        case .reviewMove: return "Moved in Review in 3D"
        case .roomOpened: return "Saved outside before, moved when the room opened"
        case .estimateFallback: return "Put on a surface for the air estimate only"
        }
    }

    public static var allTexts: [String] {
        [sectionTitle, totalLabel, farLabel, notMovedLabel, footer] + VentMoveSource.allCases.map(sourceName)
    }
}
