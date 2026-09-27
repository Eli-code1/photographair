import Foundation
import IndoorAirMapperCore

/// Keeps or ends the AR session of a room when the user moves between screens, and gets the
/// session ready when the user wants to place something. The decisions are in the package
/// (`SessionLifetimeRules`). Used by the room screen, the scan flow, and the device self test.
@MainActor
struct RoomSessionController {
    let store: any ProjectStoring
    let sessionManager: ARSessionManager
    let hvacPipeline: HVACDetectionPipeline
    let gate: ScanAlignmentGate

    init(store: any ProjectStoring, sessionManager: ARSessionManager, hvacPipeline: HVACDetectionPipeline, gate: ScanAlignmentGate) {
        self.store = store
        self.sessionManager = sessionManager
        self.hvacPipeline = hvacPipeline
        self.gate = gate
    }

    init(environment: AppEnvironment) {
        store = environment.projectStore
        sessionManager = environment.arSessionManager
        hvacPipeline = environment.hvacPipeline
        gate = ScanAlignmentGate(
            store: environment.projectStore,
            sessionManager: environment.arSessionManager,
            sampler: RaycastService(sessionManager: environment.arSessionManager)
        )
    }

    func holdsSession(of roomID: UUID) -> Bool {
        sessionManager.activeRoomID == roomID
    }

    /// Tells the session about something that happened on a screen of `roomID`.
    func handle(_ event: SessionLifetimeEvent, roomID: UUID) {
        let decision = SessionLifetimeRules.decision(for: event, sessionHoldsThisRoom: holdsSession(of: roomID))
        switch decision {
        case .keep, .keepAndVerifyFrameAgain:
            // Verifying again after the app was in the background is done by the session
            // manager itself, which observes the activity of the app.
            break
        case .end:
            hvacPipeline.stop()
            sessionManager.endRoom()
            AppLog.ar.info("AR session of the room ended")
        }
    }

    /// Call before a screen lets the user place something in `roomID`, for example when
    /// "Annotate in AR" is tapped. Returns the text for the user when placing is not possible
    /// right now, nil when it is.
    ///
    /// The camera is never switched on again here for a room whose session has ended: the frame
    /// of the scan would not come back. A frame that was lost while the session kept running
    /// (for example after the app was in the background) gets one more attempt, which is what
    /// "Try Again" does.
    @discardableResult
    func prepareForPlacing(projectID: UUID, roomID: UUID) async -> String? {
        guard holdsSession(of: roomID) else {
            return SessionLifetimeRules.sessionEndedNote
        }
        if sessionManager.worldFrameState == .lost {
            sessionManager.runAnnotationConfiguration()
        }
        guard await sessionManager.waitForWorldFrame() else {
            return ARSessionManager.worldFrameLostMessage
        }
        return await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
    }
}
