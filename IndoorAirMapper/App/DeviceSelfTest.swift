#if DEBUG
// Debug builds only. Runs a room scan on a real iPad with nobody touching it, so the AR and
// RoomPlan code can be checked from the Mac:
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest scan
//
// Modes: "scan" (one room, then the coordinate frame checks), "twoRooms" (a second room is
// scanned on the same session after the first one was closed), "cancel" (a scan is cancelled).
//
// Every step prints one line that starts with "SELFTEST ". The test drives the same
// ScanFlowModel that ScanFlowView's buttons drive, and shows the real ScanFlowView while it runs.

import ARKit
import AVFoundation
import IndoorAirMapperCore
import Observation
import OSLog
import SwiftUI

@MainActor
@Observable
final class DeviceSelfTest {
    static let launchArgument = "-deviceSelfTest"
    /// Add this argument to leave the world origin where ARKit put it (on the iPad's starting point).
    static let keepOriginArgument = "-selfTestKeepOrigin"

    enum Mode: String {
        case scan, twoRooms, cancel
    }

    static let captureSeconds = 15.0
    static let shortCaptureSeconds = 8.0
    static let processingLimitSeconds = 120.0
    /// Where probe anchors are placed, in world space. Any fixed pose away from the origin works.
    static let probePosition = SIMD3<Float>(0.25, 0.50, -0.75)

    struct Target: Identifiable {
        let projectID: UUID
        let roomID: UUID
        let model: ScanFlowModel
        var id: UUID { roomID }
    }

    /// What is known about the session just before the scan is stopped.
    struct ScanEndState {
        var sample: FrameSample?
        var sessionIdentifier: UUID
        var probeID: UUID
        /// Largest distance of the camera from the world origin seen during the capture.
        var farthestCameraDistance: Float
        /// Raycast hits taken while RoomPlan was still capturing.
        var hitsDuringCapture: [SIMD3<Float>]
    }

    @ObservationIgnored let environment: AppEnvironment
    @ObservationIgnored let store: ArtifactRecordingStore
    @ObservationIgnored private let mode: Mode
    private(set) var target: Target?
    private(set) var lines: [String] = []

    private init(mode: Mode) {
        self.mode = mode
        store = ArtifactRecordingStore(wrapping: InMemoryProjectStore())
        environment = AppEnvironment(
            projectStore: store,
            featureFlags: .defaults,
            isLiDARSupported: ARSessionManager.isLiDARSupported
        )
    }

    static func requested(in arguments: [String]) -> DeviceSelfTest? {
        guard let index = arguments.firstIndex(of: launchArgument),
              arguments.indices.contains(index + 1),
              let mode = Mode(rawValue: arguments[index + 1]) else {
            return nil
        }
        return DeviceSelfTest(mode: mode)
    }

    // MARK: - Run

    func run() async {
        emit("BEGIN mode=\(mode.rawValue)")
        emit("lidarSupported=\(ARSessionManager.isLiDARSupported)")
        emit("cameraAuthorization=\(SelfTestText.describe(AVCaptureDevice.authorizationStatus(for: .video)))")
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let startedAt = Date()

        let failure: String?
        do {
            switch mode {
            case .scan: try await runScan()
            case .twoRooms: try await runTwoRooms()
            case .cancel: try await runCancel()
            }
            failure = nil
        } catch let error as SelfTestFailure {
            failure = error.reason
        } catch {
            failure = SelfTestText.oneLine(String(describing: error))
        }
        reportAppLog(since: startedAt)
        // The camera is switched off at the end so the unattended iPad does not keep it running.
        environment.hvacPipeline.stop()
        environment.arSessionManager.endRoom()
        emit(failure.map { "FAILED \($0)" } ?? "DONE")
    }

    private func runScan() async throws {
        let session = environment.arSessionManager.session
        let project = try await store.createProject(ProjectDraft(name: "Self Test", date: Date()))
        let requestedSeconds = UserDefaults.standard.double(forKey: "selfTestCaptureSeconds")
        let scan = try await scanRoom(
            named: "Self Test Room",
            in: project,
            captureSeconds: requestedSeconds > 0 ? requestedSeconds : Self.captureSeconds
        )
        await reportResult(of: scan)
        if case .complete = scan.model.phase {
            await reportSessionAfterScan(session: session, endState: scan.endState)
            await reportFrameAgreement(of: scan)
        } else {
            // The real flow releases the session after a failed scan, so the frame check cannot
            // run. The annotation configuration and the raycast are still exercised.
            emit("sessionStillRunningAfterScan=false reason=sessionReleasedAfterFailedScan")
            environment.arSessionManager.beginRoom(scan.model.roomID)
            environment.arSessionManager.markScanFrame()
            environment.arSessionManager.runAnnotationConfiguration()
            let resumed = await wait(upTo: 10) { FrameSample.read(from: session, probeID: nil)?.tracking == .normal }
            emit("fallbackAnnotationConfiguration frames=\(session.currentFrame != nil) trackingNormal=\(resumed)")
        }
        await reportRaycast()
        await reportMeshAfterScan(session: session)
        await reportControls(session: session)
    }

    /// What happens in the field when a second room is scanned: the first scan flow was closed
    /// (camera off, views gone), and a new capture starts on the same ARSession.
    private func runTwoRooms() async throws {
        let session = environment.arSessionManager.session
        let project = try await store.createProject(ProjectDraft(name: "Self Test", date: Date()))

        emit("room=1")
        let first = try await scanRoom(named: "Room One", in: project, captureSeconds: Self.shortCaptureSeconds)
        await reportResult(of: first)
        first.model.closeAfterCompletion()
        target = nil
        try await Task.sleep(for: .seconds(2))
        let frameBeforeSecondScan = FrameSample.read(from: session, probeID: nil)?.timestamp
        emit("firstScanClosed trackingQuality=\(environment.arSessionManager.trackingQuality.rawValue)")

        emit("room=2")
        let second = try await scanRoom(named: "Room Two", in: project, captureSeconds: Self.shortCaptureSeconds)
        await reportResult(of: second)
        let frameAfterSecondScan = FrameSample.read(from: session, probeID: nil)?.timestamp
        emit("secondScanRan newFrames=\((frameAfterSecondScan ?? 0) > (frameBeforeSecondScan ?? 0)) "
            + "activeRoomIsSecond=\(environment.arSessionManager.activeRoomID == second.model.roomID)")
        if case .complete = second.model.phase {
            await reportSessionAfterScan(session: session, endState: second.endState)
            await reportFrameAgreement(of: second)
        }
        let rooms = try await store.roomSummaries(projectID: project.id)
        emit("projectRooms count=\(rooms.count) complete=\(rooms.filter { $0.room.scanStatus == .complete }.count)")
        await reportRaycast()
    }

    /// Cancel must leave the room exactly as it was and switch the camera off.
    private func runCancel() async throws {
        let sessionManager = environment.arSessionManager
        let project = try await store.createProject(ProjectDraft(name: "Self Test", date: Date()))
        let room = try await store.createRoom(projectID: project.id, name: "Cancelled Room")
        let model = try await startScan(of: room)
        try await Task.sleep(for: .seconds(5))

        model.cancel()
        emit("scanCancelled phase=\(SelfTestText.describe(model.phase))")
        try await Task.sleep(for: .seconds(3))
        let lastTimestamp = FrameSample.read(from: sessionManager.session, probeID: nil)?.timestamp
        try await Task.sleep(for: .seconds(1))
        let laterTimestamp = FrameSample.read(from: sessionManager.session, probeID: nil)?.timestamp
        let after = try await store.loadRoom(projectID: project.id, roomID: room.id)
        let geometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        let sizes = await store.artifactSizes(roomID: room.id)
        emit("afterCancel roomUnchanged=\(after == room) hasGeometry=\(geometry != nil) artifactsSaved=\(sizes.count) "
            + "cameraStopped=\(lastTimestamp == laterTimestamp) activeRoomReleased=\(sessionManager.activeRoomID == nil) "
            + "phase=\(SelfTestText.describe(model.phase))")
    }

    // MARK: - Scanning

    struct FinishedScan {
        var model: ScanFlowModel
        var endState: ScanEndState
        var projectID: UUID
    }

    /// Creates the room, shows the scan flow, and starts the capture through the model.
    private func startScan(of room: RoomRecord) async throws -> ScanFlowModel {
        let sessionManager = environment.arSessionManager
        emit("roomCreated scanStatus=\(room.scanStatus.rawValue)")
        let model = ScanFlowModel(
            projectID: room.projectID,
            roomID: room.id,
            store: store,
            sessionManager: sessionManager,
            hvacPipeline: environment.hvacPipeline,
            searchesForHVAC: environment.featureFlags.automaticHVACDetection,
            captureService: ScanFlowModel.makeCaptureService(
                isLiDARSupported: environment.isLiDARSupported,
                launchArguments: ProcessInfo.processInfo.arguments,
                sessionManager: sessionManager
            )
        )
        target = Target(projectID: room.projectID, roomID: room.id, model: model)
        emit("scanFlowPresented phase=\(SelfTestText.describe(model.phase))")
        // Gives SwiftUI a moment to put the scan flow on screen before the capture starts.
        try await Task.sleep(for: .milliseconds(500))

        let frameBeforeStart = sessionManager.session.currentFrame?.timestamp
        await model.start()
        guard model.phase == .capturing else {
            throw SelfTestFailure("scan did not start, phase=\(SelfTestText.describe(model.phase))")
        }
        emit("scanStartRequested activeRoomMatches=\(sessionManager.activeRoomID == room.id)")

        let gotFrame = await wait(upTo: 10) {
            guard let timestamp = sessionManager.session.currentFrame?.timestamp else { return false }
            return timestamp != frameBeforeStart
        }
        guard gotFrame else {
            throw SelfTestFailure("no new ARFrame arrived within 10 seconds of starting the capture")
        }
        emit("arSessionStarted")
        let captureStarted = await wait(upTo: 5) { model.captureHasStarted }
        emit(captureStarted ? "roomCaptureStarted" : "roomCaptureStartNotReported")
        return model
    }

    private func scanRoom(named name: String, in project: Project, captureSeconds: Double) async throws -> FinishedScan {
        let session = environment.arSessionManager.session
        let room = try await store.createRoom(projectID: project.id, name: name)
        let model = try await startScan(of: room)

        if !ProcessInfo.processInfo.arguments.contains(Self.keepOriginArgument) {
            // Makes a lost coordinate frame visible on an iPad that nobody moves. Without this the
            // camera sits on the world origin the whole time, and a frame that was set up again
            // at the camera would look exactly like a frame that was kept. The origin is moved
            // one meter away from the iPad before RoomPlan has reported any geometry.
            var shift = matrix_identity_float4x4
            shift.columns.3 = SIMD4<Float>(1, 0, 0, 1)
            session.setWorldOrigin(relativeTransform: shift)
            emit("worldOriginShifted meters=1.0")
        }
        let farthest = try await observeCapture(session: session, model: model, seconds: captureSeconds)
        guard model.phase == .capturing else {
            throw SelfTestFailure("capture ended by itself, phase=\(SelfTestText.describe(model.phase))")
        }

        let probe = ARAnchor(name: "selftest-probe", transform: Self.probeTransform)
        session.add(anchor: probe)
        try await Task.sleep(for: .milliseconds(500))
        let endState = ScanEndState(
            sample: FrameSample.read(from: session, probeID: probe.identifier),
            sessionIdentifier: session.identifier,
            probeID: probe.identifier,
            farthestCameraDistance: farthest,
            hitsDuringCapture: raycastGrid()
        )
        emit("beforeStop \(endState.sample?.summary ?? "noFrame")")
        emit("roomPlanConfiguration \(SelfTestText.describe(session.configuration))")

        model.finish()
        emit("roomCaptureStopped pauseARSession=false")
        let finished = await wait(upTo: Self.processingLimitSeconds) {
            switch model.phase {
            case .complete, .failed: return true
            case .guidance, .capturing, .processing, .cancelled: return false
            }
        }
        guard finished else {
            throw SelfTestFailure("no result within \(Int(Self.processingLimitSeconds)) seconds, phase=\(SelfTestText.describe(model.phase))")
        }
        emit("scanFlowFinished phase=\(SelfTestText.describe(model.phase))")
        return FinishedScan(model: model, endState: endState, projectID: project.id)
    }

    private func reportResult(of scan: FinishedScan) async {
        switch scan.model.phase {
        case .complete(let completion):
            await reportSavedScan(model: scan.model, completion: completion, projectID: scan.projectID, roomID: scan.model.roomID)
        case .failed(let message):
            emit("scanFailed message=\"\(SelfTestText.oneLine(message))\"")
            await reportRoomUnchanged(projectID: scan.projectID, roomID: scan.model.roomID)
        case .guidance, .capturing, .processing, .cancelled:
            break
        }
    }

    // MARK: - Steps

    /// Returns the largest distance of the camera from the world origin during the capture.
    private func observeCapture(session: ARSession, model: ScanFlowModel, seconds: Double) async throws -> Float {
        var timestamps = Set<TimeInterval>()
        var farthest: Float = 0
        let start = Date()
        var nextReport = 3.0
        while Date().timeIntervalSince(start) < seconds, model.phase == .capturing {
            let sample = FrameSample.read(from: session, probeID: nil)
            if let sample {
                timestamps.insert(sample.timestamp)
                farthest = max(farthest, simd_length(sample.cameraPosition))
            }
            if Date().timeIntervalSince(start) >= nextReport {
                nextReport += 3.0
                emit("frames=\(timestamps.count) tracking=\(sample?.trackingDetail ?? "noFrame") "
                    + "camera=\(sample.map { SelfTestText.describe($0.cameraPosition) } ?? "none") "
                    + "meshAnchors=\(sample?.meshAnchorIDs.count ?? 0) "
                    + "polledQuality=\(environment.arSessionManager.trackingQuality.rawValue) "
                    + "polledMeshAnchors=\(environment.arSessionManager.meshAnchorCount) "
                    + "worldMapping=\(environment.arSessionManager.worldMappingStatusDescription)")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        emit("captureObserved seconds=\(Int(Date().timeIntervalSince(start))) distinctFrames=\(timestamps.count) "
            + "farthestCameraDistanceFromOrigin=\(SelfTestText.describe(farthest))")
        return farthest
    }

    private func reportSavedScan(
        model: ScanFlowModel,
        completion: ScanFlowModel.ScanCompletion,
        projectID: UUID,
        roomID: UUID
    ) async {
        if let counts = model.lastSummary?.elementCounts {
            emit("capturedRoom walls=\(counts.walls) doors=\(counts.doors) windows=\(counts.windows) "
                + "openings=\(counts.openings) floors=\(counts.floors) objects=\(counts.objects)")
        }
        // Byte counts are what the store actually received, not what the saver says it sent.
        let sizes = await store.artifactSizes(roomID: roomID)
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        emit("saved capturedRoomBytes=\(SelfTestText.describe(sizes[.capturedRoom])) "
            + "capturedRoomDataBytes=\(SelfTestText.describe(sizes[.capturedRoomData])) "
            + "usdzBytes=\(SelfTestText.describe(sizes[.usdz])) "
            + "geometrySurfaces=\(SelfTestText.describe(geometry?.surfaces.count)) "
            + "geometryObjects=\(SelfTestText.describe(geometry?.objects.count)) "
            + "geometrySource=\(geometry?.source.rawValue ?? "none")")
        for surface in geometry?.surfaces ?? [] {
            emit("surface kind=\(surface.kind.rawValue) center=\(SelfTestText.describe(surface.transform.position)) "
                + "size=\(SelfTestText.describe(surface.dimensions.simd)) normal=\(SelfTestText.describe(surface.worldNormal)) "
                + "confidence=\(surface.confidence.rawValue)")
        }
        for warning in completion.warnings {
            emit("completionWarning=\"\(SelfTestText.oneLine(warning))\"")
        }
        if let record = try? await store.loadRoom(projectID: projectID, roomID: roomID) {
            emit("roomRecord scanStatus=\(record.scanStatus.rawValue) "
                + "geometrySource=\(record.geometrySource?.rawValue ?? "none") "
                + "scanCompletedAtSet=\(record.scanCompletedAt != nil) doorState=\(record.doorState.rawValue)")
        } else {
            emit("roomRecord unreadable")
        }
    }

    private func reportRoomUnchanged(projectID: UUID, roomID: UUID) async {
        let record = try? await store.loadRoom(projectID: projectID, roomID: roomID)
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        emit("roomAfterFailure scanStatus=\(record?.scanStatus.rawValue ?? "unreadable") hasGeometry=\(geometry != nil)")
    }

    private func reportRaycast() async {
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

    /// Prints what the app logged during the test. The console of devicectl shows only standard
    /// output, and the log is where the scan code explains skipped elements and failed saves.
    private func reportAppLog(since start: Date) {
        do {
            let logStore = try OSLogStore(scope: .currentProcessIdentifier)
            let predicate = NSPredicate(format: "subsystem == %@", "edu.wisc.pathology.IndoorAirMapper")
            let entries = try logStore.getEntries(at: logStore.position(date: start), matching: predicate)
            for case let entry as OSLogEntryLog in entries {
                emit("log [\(entry.category)] \(SelfTestText.oneLine(entry.composedMessage))")
            }
        } catch {
            emit("log unavailable reason=\(SelfTestText.oneLine(String(describing: error)))")
        }
    }

    // MARK: - Helpers

    static var probeTransform: simd_float4x4 {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4<Float>(probePosition, 1)
        return transform
    }

    func wait(upTo seconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    func emit(_ text: String) {
        print("SELFTEST \(text)")
        // Standard output is a pipe when launched from devicectl, so it is flushed line by line.
        fflush(stdout)
        lines.append(text)
    }
}
#endif
