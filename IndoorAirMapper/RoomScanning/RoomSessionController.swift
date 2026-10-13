import ARKit
import Foundation
import IndoorAirMapperCore

/// Keeps or ends the AR session of a room when the user moves between screens, and gets the
/// session ready when the user wants to place something. The decisions are in the package
/// (`SessionLifetimeRules`): since task 73 the camera runs only while a camera screen shows, so
/// closing the scan flow or the annotation screen ends the session (`handle`), and the next
/// camera screen comes back with the saved map (`beginComeBack`). Used by the room screen, the
/// scan flow, the annotation screen, and the device self test.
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
            sampler: DepthSampler(sessionManager: environment.arSessionManager)
        )
    }

    /// True when the scan of the room was called aligned by a rule that is no longer trusted,
    /// and the position was not confirmed against the real room since. The room screen shows
    /// `ScanRules.olderCheckNote` then, and placing asks for "Check Position" first.
    func needsOlderCheck(projectID: UUID, roomID: UUID) async -> Bool {
        guard holdsSession(of: roomID) else { return false }
        let document = await gate.storedDocument(projectID: projectID, roomID: roomID)
        return ScanRules.needsPositionCheckBeforePlacing(
            document, positionWasConfirmedInThisSession: sessionManager.hasPassedPositionCheck
        )
    }

    /// What the room screen says about a scan that was called aligned by a rule that is no
    /// longer trusted, nil for nothing. It goes by the verdict of today, and it is shown
    /// whether or not the AR session holds the room.
    func olderScanNote(projectID: UUID, roomID: UUID) async -> String? {
        let document = await gate.storedDocument(projectID: projectID, roomID: roomID)
        return ScanRules.olderScanNote(
            for: document,
            positionWasConfirmedInThisSession: holdsSession(of: roomID) && sessionManager.hasPassedPositionCheck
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

    /// Task 53: starts the session of `roomID` from the map that was saved with its scan, so
    /// that ARKit can find the room again. Returns false when the room has no map that can be
    /// read. A session that holds another room ends first, as when a scan of another room begins.
    /// Call from the screen that shows the camera: the user has to look around.
    func beginComeBack(projectID: UUID, roomID: UUID) async -> Bool {
        guard !holdsSession(of: roomID) else { return true }
        guard let onDisk = await WorldMapFiles.read(store: store, projectID: projectID, roomID: roomID),
              let map = ARSessionManager.loadWorldMap(from: onDisk.mapURL) else {
            AppLog.record("ar", "come back: the room has no world map that can be read")
            return false
        }
        if let held = sessionManager.activeRoomID {
            handle(.scanOfAnotherRoomBegan, roomID: held)
        }
        AppLog.record("ar", "come back: map of the scan status=\(onDisk.record?.mappingStatus.rawValue ?? "unknown") "
            + "bytes=\(onDisk.record?.bytes ?? -1) savedAt=\(onDisk.record.map { ISO8601DateFormatter().string(from: $0.savedAt) } ?? "unknown")")
        sessionManager.beginComeBack(roomID, map: map)
        return true
    }

    /// Call before a screen lets the user place something in `roomID`, for example when
    /// "Place Samplers and Vents" is tapped while the session holds the room, and for "Try
    /// Again". Returns the text for the user when placing is not possible right now, nil when
    /// it is.
    ///
    /// The camera is never switched on again here for a room whose session has ended: the frame
    /// of the scan would not come back without the map. That is `beginComeBack`, which the
    /// annotation screen calls (task 73: the ordinary way after any camera screen was closed).
    ///
    /// When the frame is unverified (the app was in the background, tracking was lost), this
    /// makes one attempt to confirm the position against the real room, which takes up to
    /// `FrameVerificationRules.timeLimitSeconds` while the user looks around. So call it from a
    /// screen that shows the camera and `sessionManager.frameMessage`. A screen without the
    /// camera passes `confirmingPosition: false` and gets the text back at once.
    @discardableResult
    func prepareForPlacing(projectID: UUID, roomID: UUID, confirmingPosition: Bool = true) async -> String? {
        guard holdsSession(of: roomID) else {
            return SessionLifetimeRules.sessionEndedNote
        }
        // The room is held, so the camera should be on. It is not when the session stopped by
        // itself. After a lost frame, running the configuration again is the new attempt.
        let cameraIsOff = !sessionManager.isCameraRunning
        let frameIsLost = sessionManager.worldFrameState == .lost
        if (cameraIsOff || frameIsLost), !sessionManager.hasGivenUpOnFrame {
            AppLog.record("ar", "prepareForPlacing runs the session again: cameraIsOff=\(cameraIsOff) frameIsLost=\(frameIsLost)")
            sessionManager.runAnnotationConfiguration()
        }
        _ = await sessionManager.waitForWorldFrame()
        if await needsOlderCheck(projectID: projectID, roomID: roomID) {
            sessionManager.requirePositionCheck()
        }
        if confirmingPosition, sessionManager.worldFrameState == .unverified {
            await gate.verifyFrame(projectID: projectID, roomID: roomID)
        }
        guard sessionManager.worldFrameState == .held else {
            return sessionManager.frameMessage ?? WorldFrameTexts.lostMessage
        }
        return await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
    }
}
