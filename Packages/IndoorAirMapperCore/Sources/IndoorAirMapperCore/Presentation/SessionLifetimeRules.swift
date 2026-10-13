import Foundation

/// Something the user or the system does that could end the AR session of a room.
public enum SessionLifetimeEvent: Equatable, Sendable {
    /// "Later" on the scan completion screen.
    case scanCompletionClosed
    case annotationClosed
    /// The room screen went out of view. It is still on the navigation path when another screen
    /// was pushed or presented on top of it (Review in 3D, the scan flow, annotation).
    case roomScreenDisappeared(roomIsStillOnNavigationPath: Bool)
    case scanOfAnotherRoomBegan
    /// The app went to the background or the screen was locked.
    case appBackgrounded
    /// Task 53: the annotation screen of a visit that came back with the saved map was closed
    /// before ARKit found the room. Nothing about the frame is known, so the visit ends.
    case annotationClosedBeforeTheRoomWasFound
}

public enum SessionLifetimeDecision: Equatable, Sendable {
    case keep
    /// ARKit is interrupted by the system. The session is kept, and the coordinate frame is
    /// verified again before anything may be placed.
    case keepAndVerifyFrameAgain
    case end
}

/// When the AR session of a room ends.
///
/// Task 73: the camera runs only while a camera screen shows (the scan flow, placing with the
/// camera). Closing such a screen ends the session, and the camera stops with it. Between camera
/// screens the map saved with the scan brings the iPad back: the next camera screen starts the
/// session from the map and ARKit finds the room again (`canComeBack`, "Coming back to a room"
/// in docs/AR-SESSION-RULES.md). Leaving the room and a scan of another room end the session
/// too, whatever it holds. Design batch B: there is no button to end it by hand.
///
/// Before task 73 the camera stayed on for as long as the user stayed in the room, because a
/// session that was switched off did not find its place again without a map. The room screen
/// then showed where the iPad stood; now it shows nothing about the iPad's place.
public enum SessionLifetimeRules {
    /// Not shown since task 73: the room screen never holds a running session. Kept while
    /// `AppMessage.roomSessionActive` reads it; the controller removes both together.
    public static let sessionActiveNote = "You can place with the camera until you leave this room."

    /// The one note of the room screen about placing with the camera: a scanned room without
    /// the map of its scan (scanned before task 53) cannot come back, so the button is not there.
    public static let sessionEndedNote = "To add or move things, use Review in 3D. To place with the camera again, scan the room as a new room."

    /// Not shown since task 73: the camera screen itself says to look around when it finds the
    /// room, so the room screen does not repeat it. Kept while `AppMessage.roomComeBack` reads
    /// it; the controller removes both together.
    public static let comeBackNote = "Place with the camera again: open it and look around the room."

    public static let tryAgainButtonTitle = "Try Again"

    /// `sessionHoldsThisRoom` is about the room the event belongs to. An event of a room the
    /// session does not hold never ends the session of another room, with one exception: a scan
    /// that begins takes the session over, whatever it held.
    /// Whether the annotation configuration has to be run on the session. Every run moves the
    /// world origin (measured on the device), so a session that already runs this configuration
    /// is left alone. After a lost frame, running it again is the new attempt ("Try Again").
    ///
    /// After a capture it is ALWAYS run, whatever the configuration of the session looks like.
    /// Measured: a run that was skipped after a capture left the camera view black.
    public static func mustRunConfiguration(
        isSessionRunning: Bool,
        runsAnnotationConfiguration: Bool,
        frameState: WorldFrameState,
        captureHasJustEnded: Bool
    ) -> Bool {
        guard !captureHasJustEnded, isSessionRunning, runsAnnotationConfiguration else { return true }
        switch frameState {
        case .held, .unverified, .restoring:
            return false
        case .lost, .notEstablished:
            return true
        }
    }

    public static func decision(for event: SessionLifetimeEvent, sessionHoldsThisRoom: Bool) -> SessionLifetimeDecision {
        if event == .scanOfAnotherRoomBegan {
            return .end
        }
        guard sessionHoldsThisRoom else { return .keep }
        switch event {
        case .scanCompletionClosed, .annotationClosed, .annotationClosedBeforeTheRoomWasFound:
            // Task 73: no camera screen shows afterwards, so the camera stops.
            return .end
        case .roomScreenDisappeared(let roomIsStillOnNavigationPath):
            return roomIsStillOnNavigationPath ? .keep : .end
        case .scanOfAnotherRoomBegan:
            return .end
        case .appBackgrounded:
            return .keepAndVerifyFrameAgain
        }
    }

    /// What the room screen says about placing with the camera, nil when there is nothing to
    /// say. Task 73: the room screen says nothing about the iPad's place. While the session
    /// holds the room the button is there; a room that can come back (`canComeBack`, task 53)
    /// has the button too, and the camera screen says to look around. The one line left is for
    /// a scanned room without the map of its scan, which has no button.
    public static func roomNote(scanStatus: ScanStatus, geometrySource: GeometrySource?, sessionHoldsThisRoom: Bool, canComeBack: Bool = false) -> String? {
        guard !sessionHoldsThisRoom, !canComeBack else { return nil }
        guard scanStatus == .complete, geometrySource == .roomPlan else { return nil }
        return sessionEndedNote
    }

    /// Task 53: a room that was scanned with RoomPlan and has the map of its scan can come back:
    /// a session that ended can be started again from the map, and ARKit can find the room. A
    /// room without the map (every room scanned before task 53) keeps the rule that a session
    /// that has ended does not come back.
    public static func canComeBack(scanStatus: ScanStatus, geometrySource: GeometrySource?, hasWorldMap: Bool) -> Bool {
        scanStatus == .complete && geometrySource == .roomPlan && hasWorldMap
    }
}
