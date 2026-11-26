import Foundation

/// What the annotation screen's model does on Done: the vent search of the room stops. Every change was saved when it
/// was made. The session itself ends with the camera screen since task 73: `AnnotateView.close` reports the close
/// (`RoomSessionController.beginClosingCameraScreen`, `.annotationClosed`), and the camera stops (audit ANNO-10; this
/// comment said the session was kept).
public enum AnnotateCloseRule {
    public enum Action: String, CaseIterable, Sendable {
        case stopCandidateDetection
    }

    /// Task 111: `returnsToTheScan` when the screen placed the CO2 sensor from the Room Scanned screen, which shows
    /// again in the same session: the vent search of that screen goes on as it was.
    public static func actions(isRoomActive: Bool, returnsToTheScan: Bool = false) -> [Action] {
        isRoomActive && !returnsToTheScan ? [.stopCandidateDetection] : []
    }
}
