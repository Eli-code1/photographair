import Foundation

/// What the live annotation screen does on Done. There is deliberately no action that pauses or
/// ends the AR session: the room's coordinate frame is kept while the user stays in the room
/// (field finding 2026-09-27), and every change was saved when it was made.
public enum AnnotateCloseRule {
    public enum Action: String, CaseIterable, Sendable {
        case stopCandidateDetection
    }

    public static func actions(isRoomActive: Bool) -> [Action] {
        isRoomActive ? [.stopCandidateDetection] : []
    }
}
