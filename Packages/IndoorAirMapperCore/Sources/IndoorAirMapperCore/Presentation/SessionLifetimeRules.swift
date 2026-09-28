import Foundation

/// Something the user or the system does that could end the AR session of a room.
public enum SessionLifetimeEvent: Equatable, Sendable {
    /// "Done" on the scan completion screen.
    case scanCompletionClosed
    case annotationClosed
    /// The room screen went out of view. It is still on the navigation path when another screen
    /// was pushed or presented on top of it (Review in 3D, the scan flow, annotation).
    case roomScreenDisappeared(roomIsStillOnNavigationPath: Bool)
    case scanOfAnotherRoomBegan
    /// "End AR Session" on the room screen.
    case endSessionTapped
    /// The app went to the background or the screen was locked.
    case appBackgrounded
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
/// Measured on the device: once the camera was switched off, ARKit did not find its place in the
/// room again (tracking stayed in "relocalizing"), so the coordinate frame of the scan was lost.
/// The ordinary workflow must not depend on that. The camera therefore stays on for as long as
/// the user stays in the room, and the session ends only when the user leaves the room, starts
/// a scan of another room, or asks for it.
public enum SessionLifetimeRules {
    public static let sessionActiveNote = "AR session active for this room. "
        + "You can place samplers and vents in AR until you leave this room."

    public static let sessionEndedNote = "AR placement was available right after the scan. "
        + "You can still edit annotations and type positions in Review in 3D. "
        + "To place in AR again, scan the room as a new room."

    public static let placeNowNote = "Place samplers and vents now, while the AR session for this room is active."

    public static let endSessionButtonTitle = "End AR Session"
    public static let doneButtonTitle = "Done"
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
        case .scanCompletionClosed, .annotationClosed:
            return .keep
        case .roomScreenDisappeared(let roomIsStillOnNavigationPath):
            return roomIsStillOnNavigationPath ? .keep : .end
        case .endSessionTapped, .scanOfAnotherRoomBegan:
            return .end
        case .appBackgrounded:
            return .keepAndVerifyFrameAgain
        }
    }

    /// What the room screen says about placing in AR, nil when there is nothing to say
    /// (a room that was never scanned, or demonstration data).
    public static func roomNote(scanStatus: ScanStatus, geometrySource: GeometrySource?, sessionHoldsThisRoom: Bool) -> String? {
        if sessionHoldsThisRoom {
            return sessionActiveNote
        }
        guard scanStatus == .complete, geometrySource == .roomPlan else { return nil }
        return sessionEndedNote
    }
}
