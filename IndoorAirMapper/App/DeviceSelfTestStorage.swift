#if DEBUG
// Debug builds only. The parts of DeviceSelfTest that look at what was saved: results of a scan,
// the files on disk, the rescan guard, and reading the last scan back after a relaunch.

import Foundation
import IndoorAirMapperCore
import RoomPlan
import simd

extension DeviceSelfTest {
    func reportResult(of scan: FinishedScan) async {
        switch scan.model.phase {
        case .complete(let completion):
            await reportSavedScan(model: scan.model, completion: completion, projectID: scan.projectID)
        case .failed(let message):
            emit("scanFailed message=\"\(SelfTestText.oneLine(message))\"")
            let record = try? await store.loadRoom(projectID: scan.projectID, roomID: scan.model.roomID)
            let geometry = try? await store.loadGeometry(projectID: scan.projectID, roomID: scan.model.roomID)
            emit("roomAfterFailure scanStatus=\(record?.scanStatus.rawValue ?? "unreadable") hasGeometry=\(geometry != nil)")
        case .preparing, .rescanBlocked, .guidance, .starting, .capturing, .processing, .cancelled:
            break
        }
    }

    private func reportSavedScan(model: ScanFlowModel, completion: ScanFlowModel.ScanCompletion, projectID: UUID) async {
        if let counts = model.lastSummary?.elementCounts {
            emit("capturedRoom walls=\(counts.walls) doors=\(counts.doors) windows=\(counts.windows) "
                + "openings=\(counts.openings) floors=\(counts.floors) objects=\(counts.objects)")
        }
        await reportFiles(projectID: projectID, roomID: model.roomID)
        await reportGeometry(projectID: projectID, roomID: model.roomID)
        for warning in completion.warnings {
            emit("completionWarning=\"\(SelfTestText.oneLine(warning))\"")
        }
        await reportRoomRecord(projectID: projectID, roomID: model.roomID)
    }

    /// Sizes of the files of a room, read from disk through the URLs the store hands out.
    /// This is what is really on the iPad, not what the saving code says it wrote.
    func reportFiles(projectID: UUID, roomID: UUID) async {
        guard let folder = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) else {
            emit("files roomFolder=none (the store has no disk backing)")
            return
        }
        var parts = ["room.json=\(Self.size(of: folder.appendingPathComponent("room.json")))"]
        parts.append("room-geometry.json=\(Self.size(of: folder.appendingPathComponent("room-geometry.json")))")
        for kind in [RoomArtifact.capturedRoom, .capturedRoomData, .usdz, .scanAlignment] {
            let url = await store.artifactURL(kind, projectID: projectID, roomID: roomID)
            parts.append("\(kind.fileName)=\(url.map(Self.size(of:)) ?? "missing")")
        }
        emit("filesOnDisk \(parts.joined(separator: " "))")
        let listing = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? []
        emit("roomFolder entries=\(listing.joined(separator: ","))")
    }

    private static func size(of url: URL) -> String {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return "missing" }
        return "\(size)B"
    }

    private func reportGeometry(projectID: UUID, roomID: UUID) async {
        let loaded = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        guard let geometry = loaded else {
            emit("geometry none")
            return
        }
        emit("geometry surfaces=\(geometry.surfaces.count) objects=\(geometry.objects.count) source=\(geometry.source.rawValue)")
        for surface in geometry.surfaces {
            emit("surface kind=\(surface.kind.rawValue) center=\(SelfTestText.describe(surface.transform.position)) "
                + "size=\(SelfTestText.describe(surface.dimensions.simd)) normal=\(SelfTestText.describe(surface.worldNormal)) "
                + "confidence=\(surface.confidence.rawValue)")
        }
    }

    private func reportRoomRecord(projectID: UUID, roomID: UUID) async {
        guard let record = try? await store.loadRoom(projectID: projectID, roomID: roomID) else {
            emit("roomRecord unreadable")
            return
        }
        emit("roomRecord name=\"\(record.name)\" scanStatus=\(record.scanStatus.rawValue) "
            + "geometrySource=\(record.geometrySource?.rawValue ?? "none") "
            + "scanCompletedAtSet=\(record.scanCompletedAt != nil) doorState=\(record.doorState.rawValue)")
    }

    // MARK: - Rescan guard

    /// A room that has an annotation must not be scanned in place. No camera is needed for this.
    func runRescanGuard() async throws {
        let project = try await makeProject()
        let room = try await store.createRoom(projectID: project.id, name: "Annotated Room")

        let emptyModel = ScanFlowModel(projectID: project.id, roomID: room.id, environment: environment)
        await emptyModel.prepare()
        emit("roomWithoutAnnotations phase=\(SelfTestText.describe(emptyModel.phase))")

        let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
        _ = try await editor.load()
        try await editor.addReferencePoint(
            label: "Self test point",
            transform: try SpatialTransform(translation: SIMD3(1, 1, -1)),
            trackingQuality: .unknown,
            now: Date()
        )

        let model = ScanFlowModel(projectID: project.id, roomID: room.id, environment: environment)
        try await present(model)
        await model.prepare()
        emit("roomWithAnnotation phase=\(SelfTestText.describe(model.phase))")
        await model.start()
        emit("startWhileBlocked phase=\(SelfTestText.describe(model.phase)) "
            + "sessionUntouched=\(environment.arSessionManager.activeRoomID == nil)")

        await model.scanAsNewRoom()
        let rooms = try await store.roomSummaries(projectID: project.id)
        let annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        emit("scanAsNewRoom phase=\(SelfTestText.describe(model.phase)) modelRoomChanged=\(model.roomID != room.id) "
            + "rooms=\(rooms.map { "\"\($0.room.name)\"" }.joined(separator: ",")) "
            + "originalAnnotationsKept=\(annotations.referencePoints.count == 1)")
    }

    // MARK: - Scanning a scanned room again

    /// A scanned room without annotations is scanned again in place. The files of the first scan
    /// must be gone and the room must say "not scanned" as soon as the second capture runs,
    /// so a scan that is cancelled or fails leaves a consistent room.
    func runRescan() async throws {
        let project = try await makeProject()
        let first = try await scanRoom(named: "Rescanned Room", in: project, captureSeconds: Self.shortCaptureSeconds)
        await reportResult(of: first)
        let roomID = first.model.roomID
        guard case .complete = first.model.phase else {
            throw SelfTestFailure("the first scan did not complete")
        }

        first.model.scanAgain()
        emit("scanAgain phase=\(SelfTestText.describe(first.model.phase)) replacesExistingScan=\(first.model.replacesExistingScan)")
        await first.model.start()
        guard first.model.phase == .capturing else {
            throw SelfTestFailure("the second capture did not start, phase=\(SelfTestText.describe(first.model.phase))")
        }
        // RoomPlan's own start, not the camera's frames (the 2026-12-15 field failure had frames and no start).
        guard await wait(upTo: 10, until: { first.model.captureHasStarted }) else {
            emit("roomCaptureStartNotReported")
            first.model.cancel()
            throw SelfTestFailure("RoomPlan did not confirm the second capture's start")
        }
        try await Task.sleep(for: .seconds(3))
        emit("secondCaptureRunning")
        await reportFiles(projectID: project.id, roomID: roomID)
        let during = try await store.loadRoom(projectID: project.id, roomID: roomID)
        let geometry = try await store.loadGeometry(projectID: project.id, roomID: roomID)
        emit("roomDuringSecondCapture scanStatus=\(during.scanStatus.rawValue) geometrySource=\(during.geometrySource?.rawValue ?? "none") "
            + "scanCompletedAtSet=\(during.scanCompletedAt != nil) hasGeometry=\(geometry != nil)")

        first.model.cancel()
        try await Task.sleep(for: .seconds(1))
        let after = try await store.loadRoom(projectID: project.id, roomID: roomID)
        emit("afterCancelOfRescan phase=\(SelfTestText.describe(first.model.phase)) scanStatus=\(after.scanStatus.rawValue) "
            + "activeRoomReleased=\(environment.arSessionManager.activeRoomID == nil)")
        await reportFiles(projectID: project.id, roomID: roomID)
    }

    /// "Scan Again" and then Cancel on the guidance screen. The session still holds the frame
    /// of the scan that was not accepted, so it must be released and nothing may be placed.
    ///
    /// The test needs a scan that leaves placing locked. Short scans are often turned, so up
    /// to 5 short scans are made until one is not aligned. If all 5 line up, a sixth scan gets
    /// the verdict "suspect" forced (DEBUG switch of the model). The output says which way it went.
    func runScanAgainLeave() async throws {
        let manager = environment.arSessionManager
        let project = try await makeProject()
        var locked: (scan: FinishedScan, completion: ScanFlowModel.ScanCompletion, how: String)?
        for attempt in 1...6 {
            let forced = attempt == 6
            let scan = try await scanRoom(named: "Scan Again Room \(attempt)", in: project, captureSeconds: Self.shortCaptureSeconds) {
                if forced {
                    $0.debugForcedVerdict = .suspect
                }
            }
            guard case .complete(let completion) = scan.model.phase else {
                throw SelfTestFailure("scan \(attempt) did not complete")
            }
            emit("attempt=\(attempt) verdict=\(completion.verdict?.rawValue ?? "notSaved") forced=\(forced) "
                + "placementLocked=\(completion.placementBlockMessage != nil)")
            if completion.placementBlockMessage != nil {
                locked = (scan, completion, forced ? "forcedVerdict" : "measuredVerdict")
                break
            }
            scan.model.closeAfterCompletion()
        }
        guard let locked else {
            throw SelfTestFailure("no scan left placing locked, not even the forced one")
        }
        let model = locked.scan.model
        emit("lockedScan how=\(locked.how) verdict=\(locked.completion.verdict?.rawValue ?? "notSaved") "
            + "placementAllowed=\(manager.isPlacementAllowed) lockText=\"\(SelfTestText.oneLine(manager.placementBlockMessage ?? "none"))\"")

        model.scanAgain()
        emit("afterScanAgain phase=\(SelfTestText.describe(model.phase)) placementLocked=\(manager.placementBlockMessage != nil) "
            + "placementAllowed=\(manager.isPlacementAllowed) sessionHoldsRoom=\(manager.activeRoomID == model.roomID)")

        model.cancel()
        emit("afterLeavingFromGuidance phase=\(SelfTestText.describe(model.phase)) "
            + "activeRoomReleased=\(manager.activeRoomID == nil) worldFrameState=\(manager.worldFrameState.rawValue) "
            + "placementAllowed=\(manager.isPlacementAllowed)")
        let stored = await gate.storedDocument(projectID: project.id, roomID: model.roomID)
        emit("storedAlignment verdict=\(stored?.result.verdict.rawValue ?? "none") userOverride=\(stored.map { String($0.userOverride) } ?? "none") "
            + "acknowledgedUnchecked=\(stored.map { String($0.acknowledgedUnchecked) } ?? "none")")

        // The opposite case: a room whose scan was accepted keeps its session when the scan
        // flow is only opened and left again.
        let accepted = try await scanRoom(named: "Accepted Room", in: project, captureSeconds: Self.captureSeconds)
        guard case .complete(let completion) = accepted.model.phase else {
            throw SelfTestFailure("the accepted scan did not complete")
        }
        if completion.placementBlockMessage != nil {
            _ = await accepted.model.recordChoiceToContinue()
        }
        let reopened = ScanFlowModel(projectID: project.id, roomID: accepted.model.roomID, environment: environment)
        await reopened.prepare()
        emit("reopenedScanFlow phase=\(SelfTestText.describe(reopened.phase)) replacesExistingScan=\(reopened.replacesExistingScan)")
        reopened.cancel()
        emit("afterCancelOfReopenedFlow sessionStillHoldsRoom=\(manager.activeRoomID == accepted.model.roomID) "
            + "worldFrameState=\(manager.worldFrameState.rawValue) placementAllowed=\(manager.isPlacementAllowed)")
    }

    /// A scan whose check could not run when it ended (frame not verified) is checked when
    /// "Try Again" is tapped. The branch is forced with the DEBUG switch of the model, because
    /// it cannot be produced on demand. The camera stays on, as it does in the app.
    func runDelayedCheck() async throws {
        let manager = environment.arSessionManager
        let project = try await makeProject()
        let scan = try await scanRoom(named: "Delayed Check Room", in: project, captureSeconds: Self.captureSeconds) {
            $0.debugTreatsFrameAsNotHeld = true
        }
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("the scan did not complete")
        }
        let roomID = scan.model.roomID
        emit("afterScan verdict=\(completion.verdict?.rawValue ?? "notSaved") notChecked=\(completion.alignment?.notChecked?.rawValue ?? "no") "
            + "frameIsLost=\(completion.frameIsLost) placementLocked=\(completion.placementBlockMessage != nil) "
            + "placementAllowed=\(manager.isPlacementAllowed) sessionStillHoldsRoom=\(manager.activeRoomID == roomID) "
            + "lockText=\"\(SelfTestText.oneLine(completion.placementBlockMessage ?? "none"))\"")
        await reportStoredAlignment(projectID: project.id, roomID: roomID, label: "before")

        // Another room must not change the lock of the room the session holds.
        let other = try await store.createRoom(projectID: project.id, name: "Other Room")
        let lockBefore = manager.placementBlockMessage
        _ = await gate.prepareForPlacement(projectID: project.id, roomID: other.id)
        emit("prepareForOtherRoom lockUnchanged=\(manager.placementBlockMessage == lockBefore)")

        // What the "Try Again" button does.
        await scan.model.tryAgainToVerifyFrame()
        if case .complete(let after) = scan.model.phase {
            emit("afterTryAgain frameIsLost=\(after.frameIsLost) verdict=\(after.verdict?.rawValue ?? "notSaved") "
                + "worldFrameState=\(manager.worldFrameState.rawValue) "
                + "lockText=\"\(SelfTestText.oneLine(after.placementBlockMessage ?? "none"))\" placementAllowed=\(manager.isPlacementAllowed)")
        }
        await reportStoredAlignment(projectID: project.id, roomID: roomID, label: "after")
    }

    // MARK: - Keeping the session of a room

    /// The ordinary workflow: scan, "Done", stay on the room screen for a while, "Annotate in
    /// AR". The camera must stay on the whole time, so the coordinate frame of the scan is
    /// still there and nothing depends on ARKit finding its place again.
    func runKeepSession() async throws {
        let manager = environment.arSessionManager
        let session = manager.session
        let controller = RoomSessionController(environment: environment)
        let project = try await makeProject()
        let scan = try await scanRoom(named: "Keep Session Room", in: project, captureSeconds: Self.captureSeconds)
        await reportResult(of: scan)
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("the scan did not complete")
        }
        let roomID = scan.model.roomID
        emit("afterScan verdict=\(completion.verdict?.rawValue ?? "notSaved") frameIsLost=\(completion.frameIsLost) "
            + "worldFrameState=\(manager.worldFrameState.rawValue) placementAllowed=\(manager.isPlacementAllowed)")
        if completion.placementBlockMessage != nil {
            // The alignment check is not what this mode is about.
            let unlocked = await scan.model.recordChoiceToContinue()
            emit("choiceToContinue unlocked=\(unlocked)")
        }
        let cameraAtDone = FrameSample.read(from: session, probeID: nil)

        // "Done": the same function the button calls, then the full screen cover goes away.
        scan.model.closeAfterCompletion()
        dismissScanFlow()
        emit("doneTapped sessionHoldsRoom=\(controller.holdsSession(of: roomID)) worldFrameState=\(manager.worldFrameState.rawValue) "
            + "roomNote=\"\(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: controller.holdsSession(of: roomID)) ?? "none")\"")

        // The user looks at the room screen.
        var framesSeen = Set<TimeInterval>()
        for second in 1...30 {
            try await Task.sleep(for: .seconds(1))
            if let frame = FrameSample.read(from: session, probeID: nil) {
                framesSeen.insert(frame.timestamp)
            }
            if second % 10 == 0 {
                let marker = Self.markerDeviation(in: session)
                emit("waiting seconds=\(second) worldFrameState=\(manager.worldFrameState.rawValue) "
                    + "tracking=\(FrameSample.read(from: session, probeID: nil)?.trackingDetail ?? "noFrame") "
                    + "newFramesSeen=\(framesSeen.count) "
                    + "markerMillimeters=\(marker.map { String(format: "%.2f", $0.positionMeters * 1000) } ?? "none") "
                    + "markerYawDegrees=\(marker.map { String(format: "%.4f", $0.yawDegrees) } ?? "none")")
            }
        }

        // "Annotate in AR": the same function the button of the room screen calls.
        let message = await controller.prepareForPlacing(projectID: project.id, roomID: roomID)
        let cameraNow = FrameSample.read(from: session, probeID: nil)
        let cameraMoved = cameraAtDone.flatMap { before in cameraNow.map { simd_distance(before.cameraPosition, $0.cameraPosition) } }
        emit("annotateTapped worldFrameState=\(manager.worldFrameState.rawValue) placementAllowed=\(manager.isPlacementAllowed) "
            + "lockText=\"\(SelfTestText.oneLine(message ?? "none"))\" "
            + "cameraMovedMetersSinceDone=\(SelfTestText.describe(cameraMoved))")
        await reportRaycast()

        // The scanned walls must still be where raycasts find them.
        if let geometry = try await store.loadGeometry(projectID: project.id, roomID: roomID) {
            let batch = gate.liveSamples()
            let result = ScanAlignmentCheck.evaluate(samples: batch.samples, geometry: geometry)
            emit("alignmentAfterWaiting verdict=\(result.verdict.rawValue) agreeing=\(result.agreeingCount)/\(result.sampleCount) "
                + "depthStatus=\(batch.status.rawValue) sources=\"\(result.sourceDescription)\"")
        }

        // The annotation screen itself, opened and closed twice: its camera view belongs to
        // the room, so the camera keeps running when the screen closes.
        let cameraFailures = try await openAndCloseAnnotation(twice: true, projectID: project.id, roomID: roomID, title: "keepSession cameraView")

        // Closing the annotation screen keeps the session, leaving the room ends it.
        controller.handle(.annotationClosed, roomID: roomID)
        manager.suspendForScreenClose()
        manager.pause()
        emit("annotationClosed sessionHoldsRoom=\(controller.holdsSession(of: roomID)) placementAllowed=\(manager.isPlacementAllowed)")
        controller.handle(.roomScreenDisappeared(roomIsStillOnNavigationPath: true), roomID: roomID)
        emit("roomScreenCovered sessionHoldsRoom=\(controller.holdsSession(of: roomID))")
        controller.handle(.roomScreenDisappeared(roomIsStillOnNavigationPath: false), roomID: roomID)
        try await Task.sleep(for: .seconds(1))
        let last = FrameSample.read(from: session, probeID: nil)?.timestamp
        try await Task.sleep(for: .seconds(1))
        emit("roomScreenLeft sessionHoldsRoom=\(controller.holdsSession(of: roomID)) worldFrameState=\(manager.worldFrameState.rawValue) "
            + "cameraStopped=\(FrameSample.read(from: session, probeID: nil)?.timestamp == last) placementAllowed=\(manager.isPlacementAllowed)")
        let afterLeaving = await controller.prepareForPlacing(projectID: project.id, roomID: roomID)
        emit("annotateAfterLeaving text=\"\(SelfTestText.oneLine(afterLeaving ?? "none"))\" placementAllowed=\(manager.isPlacementAllowed)")
        if !cameraFailures.isEmpty {
            throw SelfTestFailure(cameraFailures.joined(separator: "; "))
        }
    }

    // MARK: - Reading the last scan back

    /// Run on a fresh launch after `scan`. Nothing is kept in memory between launches, so
    /// everything printed here was read from the files on the iPad (acceptance test C, spec §162).
    func runVerifyLastScan() async throws {
        let projects = try await store.listProjects()
        emit("projects total=\(projects.count) selfTest=\(projects.filter { $0.project.name.hasPrefix(Self.projectNamePrefix) }.count)")

        var newest: (project: Project, room: RoomRecord)?
        for summary in projects where summary.project.name.hasPrefix(Self.projectNamePrefix) {
            for room in try await store.roomSummaries(projectID: summary.project.id).map(\.room) {
                guard let completed = room.scanCompletedAt else { continue }
                if completed > (newest?.room.scanCompletedAt ?? .distantPast) {
                    newest = (summary.project, room)
                }
            }
        }
        guard let newest else {
            throw SelfTestFailure("no scanned self test room was found on disk")
        }
        emit("lastScan project=\"\(newest.project.name)\" room=\"\(newest.room.name)\" "
            + "secondsSinceScan=\(Int(Date().timeIntervalSince(newest.room.scanCompletedAt ?? Date())))")
        await reportRoomRecord(projectID: newest.project.id, roomID: newest.room.id)
        await reportFiles(projectID: newest.project.id, roomID: newest.room.id)
        await reportGeometry(projectID: newest.project.id, roomID: newest.room.id)
        await reportStoredAlignment(projectID: newest.project.id, roomID: newest.room.id)
        await reportCapturedRoomFile(projectID: newest.project.id, roomID: newest.room.id)
    }

    func reportStoredAlignment(projectID: UUID, roomID: UUID, label: String = "onDisk") async {
        guard let url = await store.artifactURL(.scanAlignment, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url),
              let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data) else {
            emit("storedAlignment when=\(label) unreadable")
            return
        }
        emit("storedAlignment when=\(label) schemaVersion=\(document.schemaVersion) roomMatches=\(document.roomID == roomID) "
            + "verdict=\(document.result.verdict.rawValue) agreeing=\(document.result.agreeingCount)/\(document.result.sampleCount) "
            + "ignoredSamples=\(document.result.ignoredSampleCount) userOverride=\(document.userOverride) "
            + "acknowledgedUnchecked=\(document.acknowledgedUnchecked) notChecked=\(document.notChecked?.rawValue ?? "no") "
            + "allowsPlacement=\(document.allowsPlacement)")
    }

    /// Decodes captured-room.json with RoomPlan again and converts it, to show the file is complete.
    private func reportCapturedRoomFile(projectID: UUID, roomID: UUID) async {
        guard let url = await store.artifactURL(.capturedRoom, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url) else {
            emit("capturedRoomFile missing")
            return
        }
        do {
            let room = try ScanResultSaver.capturedRoomDecoder().decode(CapturedRoom.self, from: data)
            let converted = RoomGeometryConverter.convert(room, capturedAt: Date())
            let stored = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
            emit("capturedRoomFile decodes=true walls=\(room.walls.count) floors=\(room.floors.count) objects=\(room.objects.count) "
                + "convertedSurfacesMatchStored=\(converted.surfaces == stored?.surfaces)")
        } catch {
            emit("capturedRoomFile decodes=false reason=\(SelfTestText.oneLine(String(describing: error)))")
        }
    }

    func reportRaycast() async {
        var last = "notTried"
        for attempt in 1...5 {
            switch environment.raycaster.raycastFromScreenCenter() {
            case .success(let hit):
                let normal = hit.normal.map(SelfTestText.describe) ?? "none"
                emit("raycastCenter hit=true attempt=\(attempt) position=\(SelfTestText.describe(hit.position)) normal=\(normal)")
                return
            case .failure(let error):
                last = String(describing: error)
            }
            try? await Task.sleep(for: .seconds(1))
        }
        emit("raycastCenter hit=false reason=\(last) placementAllowed=\(environment.arSessionManager.isPlacementAllowed)")
    }
}
#endif
