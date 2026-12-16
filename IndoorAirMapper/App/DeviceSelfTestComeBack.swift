#if DEBUG
// Debug builds only. The `comeBack` mode of the device self test (task 53):
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest comeBack -selfTestPauseSeconds 20
//
// 1. A room is scanned for 13 s. The map of the scan is saved with it (the line "comeBack map").
// 2. A sampler is placed at the cross through the annotation screen ("comeBack point1").
// 3. The room is ended as the user ends it: Done, then the room screen is left (endRoom, which
//    pauses the session).
// 4. The test waits -selfTestPauseSeconds (default 20). The person may lock the iPad, or carry
//    it away and back. For the comparison of step 6 the iPad must stand at the same spot again,
//    still, with the cross on the same point.
// 5. "Annotate in AR" of that room: the annotation screen starts the session from the saved map.
//    Once a second ("comeBack tick") the test prints the tracking state, the mapping status,
//    whether the marker came back and how far it is from the origin, the state of the frame,
//    the position check, and whether placing is open. The line "comeBack found" says after how
//    many seconds the room was found, "comeBack held" when the frame was confirmed.
// 6. A sampler is placed at the cross and saved. "comeBack verdict" compares its position with
//    the one of step 2: they must agree within 5 cm.
// 7. Task 64: the room is ended as the user ends it, and a new room is scanned with "Scan as
//    New Room" (the room has samplers now), as the owner did after a come back (pull d). For 8 s
//    "comeBack newScan tick" prints the tracking state, whether fresh camera pictures arrive,
//    what the capture saw, and whether the configuration still carries a map. Then the scan is
//    cancelled, and "comeBack newScan room" says what became of the new room.
//    "comeBack newScan verdict PASS" needs RoomPlan's own start, normal tracking and fresh pictures during the capture
//    (fresh pictures alone came from the camera even when RoomPlan never started, 2026-12-15).
// Task 110 (the review's success measures): "comeBack measures" says the time to placing, whether the room was
//    found, the size of the come back's correction and whether it was confirmed, and the use of the two corners.
//    With -selfTestCorners the test taps Line Up by Corners as soon as it is offered (15 s without the room) and
//    the person taps two corners of the room where the walls meet the floor.

import CoreGraphics
import Foundation
import IndoorAirMapperCore
import simd

extension DeviceSelfTest {
    static let comeBackDefaultPauseSeconds = 20
    static let comeBackToleranceMeters: Float = 0.05
    /// A little longer than the time after which the screen offers only the ways out.
    static let comeBackLongestSeconds = RoomFinding.giveUpAfterSeconds + 15
    /// Task 110: the self test lines the room up by two corners when they are offered.
    static let cornersArgument = "-selfTestCorners"

    func runComeBack() async throws {
        let manager = environment.arSessionManager
        let controller = RoomSessionController(environment: environment)
        let project = try await makeProject()
        instruction = "Hold the iPad still, pointed at the room, with the cross on a fixed point."
        let scan = try await scanRoom(named: "Come Back Room", in: project, captureSeconds: 13)
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("the scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
        }
        let roomID = scan.model.roomID
        if completion.placementBlockMessage != nil {
            // The alignment of the scan is not what this mode is about.
            let unlocked = await scan.model.recordChoiceToContinue()
            emit("comeBack choiceToContinue unlocked=\(unlocked)")
        }
        let onDisk = await WorldMapFiles.read(store: store, projectID: project.id, roomID: roomID)
        emit("comeBack map saved=\(onDisk != nil) status=\(onDisk?.record?.mappingStatus.rawValue ?? "none") "
            + "bytes=\(onDisk?.record?.bytes ?? -1) anchors=\(onDisk?.record?.anchorCount ?? -1) "
            + "marker=\(onDisk?.record?.includesTheMarker ?? false) secondsToGetTheMap=\(onDisk?.record.map { String(format: "%.2f", $0.secondsToGetTheMap) } ?? "none")")
        guard onDisk != nil else { throw SelfTestFailure("the scan saved no world map") }

        // 2. The point right after the scan.
        let first = try await placeSamplerAtTheCross("COMEBACK-SCAN", projectID: project.id, roomID: roomID, comesBack: false)
        scan.model.closeAfterCompletion()
        dismissScanFlow()

        // 3. Done, then the room screen is left.
        controller.handle(.roomScreenDisappeared(roomIsStillOnNavigationPath: false), roomID: roomID)
        emit("comeBack roomEnded activeRoom=\(manager.activeRoomID?.uuidString ?? "none") canComeBack="
            + "\(SessionLifetimeRules.canComeBack(scanStatus: .complete, geometrySource: .roomPlan, hasWorldMap: true)) "
            + "note=\"\(SessionLifetimeRules.roomNote(scanStatus: .complete, geometrySource: .roomPlan, sessionHoldsThisRoom: false, canComeBack: true) ?? "none")\" "
            + "\(manager.sessionDescription)")

        // 4. The wait.
        let requested = UserDefaults.standard.integer(forKey: Self.pauseSecondsKey)
        let pause = requested > 0 ? requested : Self.comeBackDefaultPauseSeconds
        instruction = "You can lock the iPad or carry it away. Before the time is over, bring it back to the same spot with the cross on the same point, and hold it still."
        emit("comeBack pause seconds=\(pause)")
        for left in stride(from: pause, to: 0, by: -1) {
            countdown = left
            try await Task.sleep(for: .seconds(1))
        }
        countdown = nil
        instruction = "Look around the room slowly, then aim the cross at the same point again and hold still."

        // 5. "Annotate in AR".
        let model = AnnotateModel(projectID: project.id, roomID: roomID, environment: environment, comesBack: true)
        annotation = model
        let opened = ProcessInfo.processInfo.systemUptime
        var heldAfter: Double?
        var foundReported = false
        var lastLine = ""
        while ProcessInfo.processInfo.systemUptime - opened < Self.comeBackLongestSeconds {
            try await Task.sleep(for: .seconds(1))
            let seconds = ProcessInfo.processInfo.systemUptime - opened
            let phase = model.roomFinding?.phase
            if ProcessInfo.processInfo.arguments.contains(Self.cornersArgument), model.offersCornerLineUp {
                model.lineUpByCorners()
                instruction = CornerLineUpTexts.firstCorner
                emit("comeBack corners started afterSeconds=\(String(format: "%.1f", seconds))")
            }
            if let corners = model.cornerLineUp, instruction != corners.phase.line {
                instruction = corners.phase.line
            }
            if let found = manager.comeBackFoundAfterSeconds, !foundReported {
                foundReported = true
                // After Line Up by Corners the corners set the room, not the saved map (review of task 110, minor 7).
                emit(ComeBackRecordLines.selfTest(
                    byCorners: manager.cornersSetTheRoomSinceComeBackSeconds != nil, seconds: found,
                    secondsSinceTheComeBackBegan: manager.cornersSetTheRoomSinceComeBackSeconds,
                    trackingOnTheWay: manager.comeBackTrackingStates.map(\.rawValue).joined(separator: ">")
                ))
            }
            if heldAfter == nil, manager.isFrameVerified(for: roomID) {
                heldAfter = seconds
                emit("comeBack held afterSeconds=\(String(format: "%.1f", seconds))")
            }
            let deviation = manager.lastMarkerDeviation
            let line = "comeBack tick seconds=\(Int(seconds)) phase=\(phase?.rawValue ?? "none") "
                + "tracking=\(manager.trackingCondition.rawValue) mapping=\(manager.worldMappingStatusDescription) "
                + "markerBack=\(manager.comeBackMarkerSeen) markerOffMeters=\(deviation.map { String(format: "%.4f", $0.positionMeters) } ?? "none") "
                + "markerOffDegrees=\(deviation.map { String(format: "%.3f", $0.yawDegrees) } ?? "none") "
                + "frame=\(manager.worldFrameState.rawValue) checking=\(manager.isVerifyingFrame) "
                + "check=\(manager.lastFrameVerificationOutcome?.rawValue ?? "notRun") givenUp=\(manager.hasGivenUpOnFrame) "
                + "placingOpen=\(model.isPlacementAllowedNow) line=\"\(SelfTestText.oneLine(model.placementStatusMessage ?? "none"))\""
            emit(line)
            lastLine = line
            if model.isPlacementAllowedNow || manager.hasGivenUpOnFrame || phase == .notFound { break }
        }
        emit(manager.comeBackMeasures.recordLine.replacingOccurrences(of: "come back measures:", with: "comeBack measures"))
        if let check = manager.lastFrameVerification {
            emit("comeBack check outcome=\(manager.lastFrameVerificationOutcome?.rawValue ?? "notRun") sources=\"\(check.sourceDescription)\" "
                + "verdict=\(check.verdict.rawValue) walls=\(check.agreeingCount)/\(check.sampleCount) floorSamples=\(check.floorSampleCount)")
        }
        guard model.isPlacementAllowedNow else {
            model.close()
            annotation = nil
            throw SelfTestFailure("placing did not open after coming back; last: \(lastLine)")
        }

        // 6. The point after coming back.
        let second = try await placeSampler("COMEBACK-VISIT", in: model)
        model.close()
        annotation = nil
        let stored = try await store.loadAnnotations(projectID: project.id, roomID: roomID).samplers
        let visit = stored.first { $0.samplerID == "COMEBACK-VISIT" }
        emit("comeBack provenance scan=\(stored.first { $0.samplerID == "COMEBACK-SCAN" }?.provenance.placedAfterRelocalization.map { "\($0)" } ?? "none") "
            + "visit=\(visit?.provenance.placedAfterRelocalization.map { "\($0)" } ?? "none")")
        let apart = simd_distance(first, second)
        let difference = second - first
        let passes = apart <= Self.comeBackToleranceMeters
        emit("comeBack verdict \(passes ? "PASS" : "FAIL") point1=\(SelfTestText.describe(first)) point2=\(SelfTestText.describe(second)) "
            + "distanceMeters=\(String(format: "%.3f", apart)) horizontalMeters=\(String(format: "%.3f", simd_length(SIMD2(difference.x, difference.z)))) "
            + "verticalMeters=\(String(format: "%.3f", difference.y)) toleranceMeters=\(Self.comeBackToleranceMeters)")
        let newScanRan = try await scanAfterComingBack(projectID: project.id, roomID: roomID, controller: controller)
        instruction = "Done. You can put the iPad down."
        if !newScanRan {
            throw SelfTestFailure("the new scan after coming back did not run")
        }
        if !passes {
            throw SelfTestFailure("the same point came out \(String(format: "%.3f", apart)) m apart")
        }
    }

    /// Task 64, step 7: a new room scanned after the come back. Returns true when the capture ran.
    private func scanAfterComingBack(projectID: UUID, roomID: UUID, controller: RoomSessionController) async throws -> Bool {
        let manager = environment.arSessionManager
        controller.handle(.roomScreenDisappeared(roomIsStillOnNavigationPath: false), roomID: roomID)
        emit("comeBack newScan roomEnded activeRoom=\(manager.activeRoomID?.uuidString ?? "none") "
            + "mapInConfiguration=\(manager.runningConfigurationHasWorldMap) \(manager.sessionDescription)")
        instruction = "Turn slowly to another part of the room and keep the iPad moving gently."
        let model = ScanFlowModel(projectID: projectID, roomID: roomID, environment: environment)
        try await present(model)
        await model.prepare()
        await model.scanAsNewRoom()
        let newRoomID = model.roomID
        emit("comeBack newScan scanAsNewRoom phase=\(SelfTestText.describe(model.phase)) newRoom=\(newRoomID != roomID)")
        await model.start()
        emit("comeBack newScan started phase=\(SelfTestText.describe(model.phase)) "
            + "resetDroppedMap=\(manager.lastScanResetDroppedWorldMap.map { "\($0)" } ?? "noReset") "
            + "mapInConfiguration=\(manager.runningConfigurationHasWorldMap) \(manager.sessionDescription)")
        var trackingStates: [TrackingCondition] = []
        var freshTicks = 0
        var lastFrameTime = manager.session.currentFrame?.timestamp
        for second in 1...8 {
            try await Task.sleep(for: .seconds(1))
            let tracking = manager.trackingCondition
            if trackingStates.last != tracking { trackingStates.append(tracking) }
            let frameTime = manager.session.currentFrame?.timestamp
            let fresh = frameTime != nil && frameTime != lastFrameTime
            if fresh { freshTicks += 1 }
            lastFrameTime = frameTime
            let coverage = model.captureCoverage
            emit("comeBack newScan tick seconds=\(second) phase=\(SelfTestText.describe(model.phase)) tracking=\(tracking.rawValue) "
                + "freshPicture=\(fresh) frameAge=\(manager.newestFrameAgeSeconds.map { String(format: "%.2f", $0) } ?? "none") "
                + "captureStarted=\(model.captureHasStarted) roomData=\(model.captureHadRoomData) walls=\(coverage.wallSampleCount) "
                + "directions=\(coverage.wallDirectionCount) floor=\(coverage.floorSampleCount) "
                + "mapInConfiguration=\(manager.runningConfigurationHasWorldMap) "
                + "warning=\"\(SelfTestText.oneLine(model.captureWarning(at: Date()) ?? "none"))\"")
            if model.phase != .capturing { break }
        }
        let roomPlanStarted = model.captureHasStarted
        let ran = roomPlanStarted && trackingStates.contains(.normal) && freshTicks >= 4 && model.phase == .capturing
        let phaseAtEnd = SelfTestText.describe(model.phase)
        model.cancel()
        dismissScanFlow()
        try await Task.sleep(for: .seconds(1))
        let rooms = try await store.roomSummaries(projectID: projectID)
        let newRoom = rooms.first { $0.room.id == newRoomID }?.room
        let original = rooms.first { $0.room.id == roomID }?.room
        let samplers = try await store.loadAnnotations(projectID: projectID, roomID: roomID).samplers.count
        emit("comeBack newScan room outcome=\(model.lastUnsavedScanOutcome?.rawValue ?? "none") newRoomKept=\(newRoom != nil) "
            + "newRoomScanStatus=\(newRoom?.scanStatus.rawValue ?? "removed") roomData=\(model.captureHadRoomData) "
            + "originalScanStatus=\(original?.scanStatus.rawValue ?? "missing") originalSamplers=\(samplers) "
            + "rooms=\(rooms.map { "\"\($0.room.name)\"" }.joined(separator: ","))")
        emit("comeBack newScan verdict \(ran ? "PASS" : "FAIL") trackingOnTheWay=\(trackingStates.map(\.rawValue).joined(separator: ">")) "
            + "roomPlanStarted=\(roomPlanStarted) freshTicks=\(freshTicks)/8 phaseAtEnd=\(phaseAtEnd)")
        return ran
    }

    /// Opens the annotation screen, waits until placing is open, and places a sampler at the cross.
    private func placeSamplerAtTheCross(_ samplerID: String, projectID: UUID, roomID: UUID, comesBack: Bool) async throws -> SIMD3<Float> {
        let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment, comesBack: comesBack)
        annotation = model
        let ready = await wait(upTo: 30) { !model.isPreparing && model.isPlacementAllowedNow }
        emit("comeBack annotationOpened sampler=\(samplerID) ready=\(ready) status=\"\(SelfTestText.oneLine(model.placementStatusMessage ?? "none"))\"")
        guard ready else {
            model.close()
            annotation = nil
            throw SelfTestFailure("placing did not open for \(samplerID)")
        }
        let position = try await placeSampler(samplerID, in: model)
        model.close()
        annotation = nil
        return position
    }

    /// Place at the cross, then Save, the way the buttons do. Returns the saved position.
    private func placeSampler(_ samplerID: String, in model: AnnotateModel) async throws -> SIMD3<Float> {
        for _ in 1...5 {
            model.message = nil
            model.choose(.sampler)
            model.chooseSamplerType(model.preselectedSamplerType)
            model.place()
            if await wait(upTo: 2, until: { model.sheet == .samplerForm }) { break }
            emit("comeBack placeRefused sampler=\(samplerID) message=\"\(SelfTestText.oneLine(model.message ?? "none"))\"")
            model.cancelMode()
        }
        guard model.sheet == .samplerForm, let hit = model.pendingSampler?.hit else {
            throw SelfTestFailure("\(samplerID) could not be placed")
        }
        model.pendingSampler?.values.samplerID = samplerID
        model.pendingSampler?.values.samplerType = "Apollo"
        let saved = await model.saveSampler()
        if saved { model.sheet = nil }
        emit("comeBack point sampler=\(samplerID) saved=\(saved) position=\(SelfTestText.describe(hit.position)) tracking=\(hit.trackingQuality.rawValue)")
        guard saved else { throw SelfTestFailure("\(samplerID) could not be saved: \(model.message ?? "no message")") }
        try await Task.sleep(for: .milliseconds(800))
        return hit.position
    }
}
#endif
