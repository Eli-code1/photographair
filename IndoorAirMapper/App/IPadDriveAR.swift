#if DEBUG
// Debug builds only. The `ar` scenario of the iPad's drive: real ARKit through the real
// `ARSessionManager` (docs/AR-SESSION-RULES.md), with an iPad nobody moves. The world map goes through
// the real save and the real come back, and the placement point through the real CO2 placement screen.
// The `ar` scenario's own camera pictures stay in the app's temporary folder; the screen drive's shots of camera
// screens (`IPadDriveScreens.cameraShot`, with the live camera in them) go to Documents/ipad-drive-shots.

import ARKit
import CoreImage
import CryptoKit
import IndoorAirMapperCore
import SwiftUI

extension IPadDrive {
    /// A room held by the shared session, with a model made of what the camera sees.
    struct ARRoom {
        let project: Project
        let room: RoomRecord
        /// False when the camera saw no plane to make a room model of.
        let hasModel: Bool
    }

    var manager: ARSessionManager { environment.arSessionManager }
    var controller: RoomSessionController { RoomSessionController(environment: environment) }
    var gate: ScanAlignmentGate {
        ScanAlignmentGate(store: store, sessionManager: manager, sampler: DepthSampler(sessionManager: manager))
    }

    // MARK: The session of the room

    /// The session as a scan leaves it, from the camera on: the room begins, the marker goes on the
    /// origin, the annotation configuration runs (the same three calls as the self test when a scan
    /// has failed). Only the capture by RoomPlan is left out, because it needs someone walking.
    /// `walks`: first someone carries the iPad around the room, and the map of that walk is saved.
    func startARRoom(named name: String, walks: Bool = false) async throws -> ARRoom? {
        let (project, room) = try await makeRoom(named: name)
        guard ARWorldTrackingConfiguration.isSupported else {
            fail("ARKit position", "not supported on this iPad")
            return nil
        }
        note("this iPad", "lidar=\(ARSessionManager.isLiDARSupported) depth=\(ARSessionManager.isDepthSupported)")
        let started = ProcessInfo.processInfo.systemUptime
        if walks { instruction = IPadDriveWalk.walkLine }
        manager.beginRoom(room.id)
        manager.markScanFrame()
        manager.runAnnotationConfiguration()
        let normal = await wait(upTo: 60) { manager.trackingCondition == .normal }
        let seconds = ProcessInfo.processInfo.systemUptime - started
        check(normal, "ARKit position normal", "after \(String(format: "%.1f", seconds)) s, tracking=\(manager.trackingCondition.rawValue) \(manager.sessionDescription)")
        guard normal else { return nil }
        // Someone carrying the iPad may already be moving: then the position check decides later, as
        // it does for anyone. Only an iPad that stands still has to hold from the start.
        if walks {
            note("the frame of the room before the walk", "state=\(manager.worldFrameState.rawValue)")
        } else {
            let held = await wait(upTo: 30) { manager.worldFrameState == .held }
            check(held, "the frame of the room held", "state=\(manager.worldFrameState.rawValue)")
            guard held else { return nil }
        }
        if walks {
            await walkTheRoom()
            guard await saveTheMap(projectID: project.id, roomID: room.id) else { return nil }
        }

        let hasModel = await buildRoomModel(project: project, room: room)
        await recordAlignment(project: project, room: room, hasModel: hasModel)
        return ARRoom(project: project, room: room, hasModel: hasModel)
    }

    /// Asks the person to carry the iPad, until the map is mapped or the time is up, and logs every
    /// change of the status and what it reached.
    private func walkTheRoom() async {
        // The camera behind the line, so the person sees what the iPad sees (build 80).
        show(SelfTestCameraView())
        let started = ProcessInfo.processInfo.systemUptime
        var last: WorldMappingStatus?
        var best = WorldMappingStatus.notAvailable
        var elapsed = 0.0
        repeat {
            let status = manager.currentMappingStatus
            if status != last {
                note("the map during the walk", "status=\(status.rawValue) afterSeconds=\(String(format: "%.1f", elapsed)) frame=\(manager.worldFrameState.rawValue) tracking=\(manager.trackingCondition.rawValue)")
                last = status
            }
            best = max(best, status)
            instruction = IPadDriveWalk.walkLine + "\n\n" + IPadDriveWalk.progressLine(best: best, secondsLeft: IPadDriveWalk.longestWalkSeconds - elapsed)
            await pause(0.5)
            elapsed = ProcessInfo.processInfo.systemUptime - started
        } while !IPadDriveWalk.mapIsReady(status: manager.currentMappingStatus, elapsedSeconds: elapsed)
        show(nil)
        let reached = manager.currentMappingStatus
        check(reached.isGoodForComingBack, "the map reached by the walk", "status=\(reached.rawValue) seconds=\(String(format: "%.1f", elapsed)) bound=\(Int(IPadDriveWalk.longestWalkSeconds))")
    }

    /// Walls and a floor from the planes ARKit found, saved as the room's real model file.
    private func buildRoomModel(project: Project, room: RoomRecord) async -> Bool {
        var planes: [IPadDriveSeenPlane] = []
        // Looks for a while: an iPad that stands still finds planes slowly.
        _ = await wait(upTo: 25) {
            planes = seenPlanes()
            return planes.contains { abs($0.normal.y) < 0.3 } && planes.contains { abs($0.normal.y) > 0.9 }
        }
        planes = seenPlanes()
        guard let geometry = IPadDriveSeenRoom.geometry(from: planes, at: Date()) else {
            note("a room model from what the camera sees", "the camera found no plane in 25 s, planes=\(planes.count)")
            return false
        }
        do {
            try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
        } catch {
            fail("a room model from what the camera sees", "not saved: \(String(describing: error))")
            return false
        }
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        let floor = geometry.surfaces.first { $0.kind == .floor }
        let sizes = walls.map { String(format: "%.2fx%.2f", $0.dimensions.x, $0.dimensions.y) }.joined(separator: ",")
        note("a room model from what the camera sees", "planes=\(planes.count) walls=\(walls.count) wallSizes=[\(sizes)] floorY=\(floor.map { String(format: "%.3f", $0.transform.position.y) } ?? "none")")
        return true
    }

    private func seenPlanes() -> [IPadDriveSeenPlane] {
        (manager.currentFrameWhileRunning?.anchors ?? []).compactMap { anchor in
            guard let plane = anchor as? ARPlaneAnchor else { return nil }
            return Self.seen(plane)
        }
    }

    private static func seen(_ plane: ARPlaneAnchor) -> IPadDriveSeenPlane {
        let transform = plane.transform
        func world(_ local: SIMD3<Float>) -> SIMD3<Float> {
            let point = transform * SIMD4<Float>(local, 1)
            return SIMD3(point.x, point.y, point.z)
        }
        // The extent lies in the local XZ plane, turned about the local Y axis.
        let halfWidth = plane.planeExtent.width / 2
        let halfHeight = plane.planeExtent.height / 2
        let turn = plane.planeExtent.rotationOnYAxis
        let along = SIMD3<Float>(cos(turn), 0, -sin(turn))
        let across = SIMD3<Float>(sin(turn), 0, cos(turn))
        let corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)].map { signs -> SIMD3<Float> in
            let first = along * Float(signs.0) * halfWidth
            let second = across * Float(signs.1) * halfHeight
            return world(plane.center + first + second)
        }
        let axis = transform.columns.1
        return IPadDriveSeenPlane(center: world(plane.center), normal: simd_normalize(SIMD3(axis.x, axis.y, axis.z)), corners: corners)
    }

    /// What the scan's own check does at its end, on the live depth; a verdict that doesn't open
    /// placing gets the same "Continue" a person gets.
    private func recordAlignment(project: Project, room: RoomRecord, hasModel: Bool) async {
        var samples: [ScanAlignmentSample] = []
        var hadDepth = false
        for _ in 0..<10 {
            let batch = gate.liveSamples()
            hadDepth = hadDepth || batch.hadDepth
            samples += batch.samples
            await pause(0.5)
        }
        let geometry = (try? await store.loadGeometry(projectID: project.id, roomID: room.id)) ?? RoomGeometry(source: .fixture, capturedAt: Date())
        let result = ScanAlignmentCheck.evaluate(samples: samples, geometry: geometry)
        let document = ScanAlignmentDocument(roomID: room.id, checkedAt: Date(), result: result)
        note("the check as after a scan", "hadDepth=\(hadDepth) samples=\(samples.count) verdict=\(result.verdict.rawValue) reason=\(result.reason?.rawValue ?? "none") "
            + "walls=\(result.agreeingCount)/\(result.sampleCount) directions=\(result.wallDirectionCount) floorSamples=\(result.floorSampleCount)")
        guard let recorded = await gate.record(document, projectID: project.id) else {
            fail("the check as after a scan", "its file wasn't saved")
            return
        }
        if !recorded.allowsPlacement {
            let choice = await gate.recordChoice(for: recorded, projectID: project.id)
            note("the check as after a scan", "the same Continue a person taps, placing blocked=\(choice.blockMessage != nil)")
        }
    }

    // MARK: ar

    func runAR(walks: Bool = false) async throws {
        guard await cameraIsAllowed() else { return }
        guard let room = try await startARRoom(named: walks ? "Drive AR walk" : "Drive AR", walks: walks) else { return }
        if walks { instruction = IPadDriveWalk.placeLine }
        let projectID = room.project.id
        let roomID = room.room.id
        saveCameraPicture("first")

        // The real placement screen, as the CO2 page opens it.
        var placed: CodableVector3?
        let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment)
        model.placesCO2Sensor = { placed = $0 }
        model.mode = .placingCO2Sensor
        show(AnnotateView(projectID: projectID, roomID: roomID, model: model))
        let open = await wait(upTo: walks ? 120 : 40) { !model.isPreparing && model.isPlacementAllowedNow }
        check(open, "placing opens", "status=\"\(model.placementStatusMessage ?? "none")\" frame=\(manager.worldFrameState.rawValue)")

        let firstHit = await centerHit(named: "before saving")
        saveCameraPicture("placing")

        // The map, through the real save at the end of a scan. The walk saved its own already.
        guard walks ? true : await saveTheMap(projectID: projectID, roomID: roomID) else {
            closeWithoutPlacing(model, projectID: projectID, roomID: roomID)
            await pause(2)
            return
        }

        // The real place button. The screen then closes by itself and the session ends.
        if open {
            model.place()
            let gotPlaced = await wait(upTo: 5) { placed != nil }
            check(gotPlaced, "the real placement of the CO2 sensor", "position=\(Self.describe(placed)) message=\"\(model.message ?? "none")\"")
            _ = await wait(upTo: 20) { manager.activeRoomID == nil }
        } else {
            closeWithoutPlacing(model, projectID: projectID, roomID: roomID)
            _ = await wait(upTo: 20) { manager.activeRoomID == nil }
        }
        check(manager.activeRoomID == nil, "closing the screen ends the session", "activeRoom=\(manager.activeRoomID?.uuidString ?? "none")")
        show(nil)
        await pause(3)

        guard let mapBefore = await mapFacts(projectID: projectID, roomID: roomID) else {
            fail("the map on disk before the come back", "there is none")
            return
        }
        check(mapBefore.record?.session == .scan, "the map on disk is the scan's", "session=\(mapBefore.record?.session?.rawValue ?? "unknown") savedOn=\(mapBefore.record?.savedOn.rawValue ?? "unknown") status=\(mapBefore.record?.mappingStatus.rawValue ?? "unknown") bytes=\(mapBefore.record?.bytes ?? -1) sha256=\(mapBefore.hash.prefix(16))")

        if walks {
            instruction = IPadDriveWalk.turnAwayLine
            await pause(IPadDriveWalk.turnAwaySeconds)
            instruction = IPadDriveWalk.comeBackLine
        }
        try await comeBack(projectID: projectID, roomID: roomID, room: room, firstHit: firstHit, mapBefore: mapBefore, walks: walks)
    }

    private func closeWithoutPlacing(_ model: AnnotateModel, projectID: UUID, roomID: UUID) {
        model.close()
        let closer = controller
        Task { await closer.closeCameraScreen(.annotationClosed, projectID: projectID, roomID: roomID) }
    }

    /// `saveWorldMap` with the end of a scan's rule. An iPad that stands still may not have a map yet:
    /// ARKit gets some time, and each try is the real path.
    private func saveTheMap(projectID: UUID, roomID: UUID) async -> Bool {
        let started = ProcessInfo.processInfo.systemUptime
        var tries = 0
        while ProcessInfo.processInfo.systemUptime - started < 60 {
            tries += 1
            if await controller.saveWorldMap(at: .endOfScan, projectID: projectID, roomID: roomID) {
                let record = await WorldMapFiles.read(store: store, projectID: projectID, roomID: roomID)?.record
                pass("the map saved at the end of the scan", "tries=\(tries) seconds=\(String(format: "%.1f", ProcessInfo.processInfo.systemUptime - started)) session=\(record?.session?.rawValue ?? "unknown") "
                    + "status=\(record?.mappingStatus.rawValue ?? "unknown") bytes=\(record?.bytes ?? -1) anchors=\(record?.anchorCount ?? -1) marker=\(record?.includesTheMarker ?? false) mappingNow=\(manager.worldMappingStatusDescription)")
                return true
            }
            await pause(5)
        }
        fail("the map saved at the end of the scan", "no map from ARKit after \(tries) tries in 60 s, mappingNow=\(manager.worldMappingStatusDescription) tracking=\(manager.trackingCondition.rawValue)")
        return false
    }

    private func comeBack(projectID: UUID, roomID: UUID, room: ARRoom, firstHit: RaycastHit?, mapBefore: (hash: String, record: WorldMapRecord?), walks: Bool = false) async throws {
        var placed: CodableVector3?
        let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment, comesBack: true)
        model.placesCO2Sensor = { placed = $0 }
        model.mode = .placingCO2Sensor
        show(AnnotateView(projectID: projectID, roomID: roomID, model: model))

        let found = await wait(upTo: RoomFinding.giveUpAfterSeconds + 15) {
            // The person is walking: the Keep Looking a person taps.
            if walks, model.roomFinding?.phase == .notFoundYet { model.keepLooking() }
            return manager.comeBackFoundAfterSeconds != nil
        }
        let deviation = manager.lastMarkerDeviation
        check(found, "come back found the room", "afterSeconds=\(manager.comeBackFoundAfterSeconds.map { String(format: "%.1f", $0) } ?? "never") trackingOnTheWay=\(manager.comeBackTrackingStates.map(\.rawValue).joined(separator: ">")) "
            + "markerSeen=\(manager.comeBackMarkerSeen) markerOffMeters=\(deviation.map { String(format: "%.4f", $0.positionMeters) } ?? "none") markerOffDegrees=\(deviation.map { String(format: "%.3f", $0.yawDegrees) } ?? "none") phase=\(model.roomFinding?.phase.rawValue ?? "none")")

        // The position check runs by itself once the room is found.
        if found {
            _ = await wait(upTo: 120) {
                // A walking person gets the checks that run by themselves too.
                model.isPlacementAllowedNow || (!walks && !manager.isConfirmingPosition && manager.lastFrameVerificationOutcome != nil)
            }
            reportPositionCheck(hasModel: room.hasModel, model: model)
        }
        // Task 110 (the review's success measures): time to placing, found, the correction, the two corners.
        note("come back measures", manager.comeBackMeasures.recordLine)

        // A come back doesn't write the map, at any moment.
        check(manager.worldMapSession == .comeBack, "the session counts as a come back", "session=\(manager.worldMapSession.rawValue)")
        for moment in WorldMapSaveMoment.allCases {
            let decision = manager.worldMapDecision(at: moment)
            let saved = await controller.saveWorldMap(at: moment, projectID: projectID, roomID: roomID)
            check(!saved && decision.skipReason == .comeBackKeepsTheScanMap, "a come back doesn't save at \(moment.rawValue)", "saved=\(saved) reason=\(decision.skipReason?.rawValue ?? "none")")
        }
        let during = await mapFacts(projectID: projectID, roomID: roomID)
        check(during?.hash == mapBefore.hash, "the map is untouched during the come back", "before=\(mapBefore.hash.prefix(16)) now=\(during?.hash.prefix(16) ?? "none")")

        if walks { instruction = IPadDriveWalk.placeLine }
        saveCameraPicture("after the come back")
        let secondHit = await centerHit(named: "after the come back")
        if let firstHit, let secondHit {
            note("the same aim before and after the come back", String(format: "apartMeters=%.3f", simd_distance(firstHit.position, secondHit.position)))
        }

        if model.isPlacementAllowedNow {
            model.place()
            let gotPlaced = await wait(upTo: 5) { placed != nil }
            check(gotPlaced, "the real placement after the come back", "position=\(Self.describe(placed)) message=\"\(model.message ?? "none")\"")
            _ = await wait(upTo: 20) { manager.activeRoomID == nil }
        } else {
            note("the real placement after the come back", "placing didn't open, status=\"\(model.placementStatusMessage ?? "none")\"")
            closeWithoutPlacing(model, projectID: projectID, roomID: roomID)
            _ = await wait(upTo: 20) { manager.activeRoomID == nil }
        }
        show(nil)
        await pause(2)
        let after = await mapFacts(projectID: projectID, roomID: roomID)
        check(after?.hash == mapBefore.hash && after?.record?.session == .scan, "the map is untouched after the come back closed", "before=\(mapBefore.hash.prefix(16)) after=\(after?.hash.prefix(16) ?? "none") session=\(after?.record?.session?.rawValue ?? "unknown")")
    }

    private func reportPositionCheck(hasModel: Bool, model: AnnotateModel) {
        let outcome = manager.lastFrameVerificationOutcome
        let result = manager.lastFrameVerification
        let facts = "outcome=\(outcome?.rawValue ?? "notRun") frame=\(manager.worldFrameState.rawValue) verdict=\(result?.verdict.rawValue ?? "none") reason=\(result?.reason?.rawValue ?? "none") "
            + "walls=\(result?.agreeingCount ?? 0)/\(result?.sampleCount ?? 0) directions=\(result?.wallDirectionCount ?? 0) floorSamples=\(result?.floorSampleCount ?? 0) "
            + "hasModel=\(hasModel) givenUp=\(manager.hasGivenUpOnFrame) placingOpen=\(model.isPlacementAllowedNow)"
        // One iPad at one spot sees one or two walls and a surface: a check that wants more can't say.
        if outcome == .passed, manager.worldFrameState == .held {
            pass("the position check", facts)
        } else if !hasModel || outcome == .couldNotRun || outcome == .sawTooLittle || outcome == .sawTooLittleButItDisagrees || outcome == nil || result?.verdict == .insufficientData {
            note("the position check couldn't be judged", facts)
        } else {
            fail("the position check", facts)
        }
    }

    /// The call the place button makes, for the point in the middle of the screen.
    private func centerHit(named name: String) async -> RaycastHit? {
        var last: PlacementError?
        var hit: RaycastHit?
        _ = await wait(upTo: 10) {
            switch environment.raycaster.raycastFromScreenCenter() {
            case .success(let found):
                hit = found
                return true
            case .failure(let error):
                last = error
                return false
            }
        }
        guard let hit else {
            note("a position at the middle of the screen \(name)", "none: \(last.map { String(describing: $0) } ?? "unknown"), frame=\(manager.worldFrameState.rawValue) tracking=\(manager.trackingCondition.rawValue)")
            return nil
        }
        let camera = manager.currentFrameWhileRunning?.camera.transform.columns.3
        let distance = camera.map { simd_distance(SIMD3($0.x, $0.y, $0.z), hit.position) }
        pass("a position at the middle of the screen \(name)", "position=\(Self.describe(CodableVector3(hit.position))) normal=\(hit.normal.map { Self.describe(CodableVector3($0)) } ?? "none") "
            + "metersFromCamera=\(distance.map { String(format: "%.2f", $0) } ?? "unknown") tracking=\(hit.trackingQuality.rawValue)")
        return hit
    }

    // MARK: Small things

    private func mapFacts(projectID: UUID, roomID: UUID) async -> (hash: String, record: WorldMapRecord?)? {
        guard let onDisk = await WorldMapFiles.read(store: store, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: onDisk.mapURL) else { return nil }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return (hash, onDisk.record)
    }

    private static func describe(_ vector: CodableVector3?) -> String {
        guard let vector else { return "none" }
        return String(format: "(%.3f,%.3f,%.3f)", vector.x, vector.y, vector.z)
    }

    /// A camera picture of this scenario in the app's temporary folder, at most three in a run. (The screen drive's
    /// camera screen shots are another thing: they go to Documents/ipad-drive-shots.)
    func saveCameraPicture(_ tag: String) {
        guard cameraPicturesSaved < Self.maximumCameraPictures, let frame = manager.currentFrameWhileRunning else { return }
        let image = CIImage(cvPixelBuffer: frame.capturedImage)
        guard let data = CIContext().jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [:]) else { return }
        cameraPicturesSaved += 1
        let name = "ipad-drive-camera-\(cameraPicturesSaved).jpg"
        do {
            try data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name))
            note("a camera picture kept on the iPad", "tag=\(tag) tmp/\(name)")
        } catch {
            fail("a camera picture kept on the iPad", String(describing: error))
        }
    }
}
#endif
