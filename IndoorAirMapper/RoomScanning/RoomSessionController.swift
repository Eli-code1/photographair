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
    ///
    /// Task 110: `again` is Find the Room after Line Up by Corners: the session holds the room without its map, and
    /// starts from the map once more (`ARSessionManager.beginComeBack(_:map:record:again:)`).
    func beginComeBack(projectID: UUID, roomID: UUID, again: Bool = false) async -> Bool {
        let startsAgain = again && sessionManager.cameBackFromTheSavedMap(for: roomID)
        guard startsAgain || !holdsSession(of: roomID) else { return true }
        guard let onDisk = await WorldMapFiles.read(store: store, projectID: projectID, roomID: roomID),
              let map = ARSessionManager.loadWorldMap(from: onDisk.mapURL) else {
            AppLog.record("ar", "come back: the room has no readable world map with a scan origin marker")
            return false
        }
        guard !Task.isCancelled else { return false }
        if let held = sessionManager.activeRoomID, !startsAgain {
            handle(.scanOfAnotherRoomBegan, roomID: held)
        }
        AppLog.record("ar", "come back: map of the scan status=\(onDisk.record?.mappingStatus.rawValue ?? "unknown") "
            + "bytes=\(onDisk.record?.bytes ?? -1) savedAt=\(onDisk.record.map { ISO8601DateFormatter().string(from: $0.savedAt) } ?? "unknown") "
            + "savedOn=\(onDisk.record?.savedOn.rawValue ?? "unknown") "
            + "session=\(onDisk.record?.session?.rawValue ?? "unknown")")
        // A come back keeps the map of the scan, so nothing here watches for a better one.
        sessionManager.beginComeBack(roomID, map: map, record: onDisk.record, again: startsAgain)
        return true
    }

    // MARK: - The map of the scan

    /// Takes the map of the room and saves it with its record when the rule says so for
    /// `moment` (`WorldMapSaveRule.decision(at:session:frame:kept:now:)`). At the end of a scan
    /// a map with the scan origin marker is saved. Later in the session of the scan only a map at least as good as
    /// the kept one, while the position is confirmed. A come back never saves. Returns true when
    /// a map was written. After the end of a scan the watch for a better map is started.
    @discardableResult
    func saveWorldMap(at moment: WorldMapSaveMoment, projectID: UUID, roomID: UUID) async -> Bool {
        guard holdsSession(of: roomID) else { return false }
        let generation = sessionManager.scanGeneration
        defer {
            if moment == .endOfScan, !Task.isCancelled, holdsSession(of: roomID), sessionManager.scanGeneration == generation {
                watchWorldMapImprovement(projectID: projectID, roomID: roomID)
            }
        }
        guard let taken = await sessionManager.takeWorldMap(for: roomID, at: moment) else { return false }
        guard !Task.isCancelled, holdsSession(of: roomID), sessionManager.scanGeneration == generation else {
            AppLog.record("ar", "world map not saved at \(moment.rawValue): the session moved on while the map was taken")
            return false
        }
        do {
            try await WorldMapFiles.save(mapData: taken.data, record: taken.record, store: store, projectID: projectID)
            if holdsSession(of: roomID), sessionManager.scanGeneration == generation {
                sessionManager.worldMapWasKept(taken.record)
            }
        } catch {
            AppLog.record("scan", "the world map could not be saved at \(moment.rawValue): \(String(describing: error).prefix(200))")
            return false
        }
        return true
    }

    /// While a camera screen shows in the session of the scan, the map is saved again whenever
    /// ARKit's mapping status improves over the kept map (extending to mapped). One look a
    /// second; the session manager keeps the one task and ends it with the visit.
    func watchWorldMapImprovement(projectID: UUID, roomID: UUID) {
        let generation = sessionManager.scanGeneration
        let task = Task { [self] in
            while !Task.isCancelled, holdsSession(of: roomID), sessionManager.scanGeneration == generation {
                if sessionManager.worldMapWouldBeKept(at: .statusImproved) {
                    await saveWorldMap(at: .statusImproved, projectID: projectID, roomID: roomID)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        sessionManager.keepWorldMapWatch(task)
    }

    /// A camera screen closes (`.annotationClosed`, `.scanCompletionClosed`). When the rules end
    /// the session of the scan, the map is taken once more first, while the camera still runs,
    /// and kept when the rule says so. A come back takes nothing. Either way a map that is not
    /// saved writes one line to the recorder. Then the session ends as `handle` ends it.
    func closeCameraScreen(_ event: SessionLifetimeEvent, projectID: UUID, roomID: UUID) async {
        let decision = SessionLifetimeRules.decision(for: event, sessionHoldsThisRoom: holdsSession(of: roomID))
        guard decision == .end else {
            handle(event, roomID: roomID)
            return
        }
        let generation = sessionManager.scanGeneration
        if sessionManager.worldMapWouldBeKept(at: .cameraScreenClosed) {
            await saveWorldMap(at: .cameraScreenClosed, projectID: projectID, roomID: roomID)
        } else {
            sessionManager.recordWorldMapNotSaved(at: .cameraScreenClosed)
        }
        // Another screen may have begun a scan or a come back of a room while the map was taken.
        guard holdsSession(of: roomID), sessionManager.scanGeneration == generation else { return }
        // Task 129: the mesh is taken once more while the camera still runs, so the points of level surfaces hold what
        // the person looked at since the scan. Only the session of the scan writes them (`LevelPointsSaveRule`).
        LevelPointsRecorder.save(at: .cameraScreenClosed, sessionManager: sessionManager, store: store, projectID: projectID, roomID: roomID)
        handle(event, roomID: roomID)
    }

    /// The screen doesn't wait for the close, the next camera screen does
    /// (`ARSessionManager.waitForCameraScreenClose`).
    func beginClosingCameraScreen(_ event: SessionLifetimeEvent, projectID: UUID, roomID: UUID) {
        let manager = sessionManager
        manager.cameraScreenCloseBegan()
        Task { [self] in
            await closeCameraScreen(event, projectID: projectID, roomID: roomID)
            manager.cameraScreenCloseEnded()
        }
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
            await confirmPosition(projectID: projectID, roomID: roomID)
        }
        guard sessionManager.worldFrameState == .held else {
            return sessionManager.frameMessage ?? WorldFrameTexts.lostMessage
        }
        return await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
    }

    /// Task 80: the checks run as `PositionCheckSequence` says. The pose settles first
    /// (`PoseSettling`), the check runs, and a failed check is run again quietly after another
    /// settle, up to `PositionCheckSequence.quietChecks` in all. Only then does the screen offer
    /// Try again (`ARSessionManager.offersTryAgainForFrame`). A check that could not run (no
    /// depth) ends the sequence at once. The screen shows `frameMessage` meanwhile.
    private func confirmPosition(projectID: UUID, roomID: UUID) async {
        let generation = sessionManager.scanGeneration
        sessionManager.positionCheckSequenceBegan()
        defer { sessionManager.positionCheckSequenceEnded() }
        // What went before counts, so the person's Try Again stays theirs.
        var checksRun = PositionCheckSequence.checksCounted(failedAttempts: sessionManager.failedPositionChecks)
        var lastOutcome: FrameVerificationOutcome?
        // A pose that does not settle in its time is checked anyway, once.
        var settleGaveUp = false
        while holdsSession(of: roomID), sessionManager.scanGeneration == generation,
              sessionManager.worldFrameState == .unverified, !Task.isCancelled {
            let step = PositionCheckSequence.step(
                found: !sessionManager.isFindingRoom(roomID),
                settled: settleGaveUp || sessionManager.isPoseSettled,
                checksRun: checksRun,
                lastOutcome: lastOutcome
            )
            AppLog.record("ar", "position check sequence: \(step.rawValue) checksRun=\(checksRun) last=\(lastOutcome?.rawValue ?? "none")")
            switch step {
            case .findTheRoom, .offerTryAgain, .done:
                return
            case .settle:
                settleGaveUp = !(await sessionManager.waitForSettledPose())
            case .check:
                settleGaveUp = false
                guard let outcome = await gate.verifyFrame(projectID: projectID, roomID: roomID) else { return }
                lastOutcome = outcome
                if outcome.countsAsAttempt {
                    checksRun += 1
                }
            }
        }
    }
}
