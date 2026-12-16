#if DEBUG
// Debug builds only. Runs a room scan on a real iPad with nobody touching it, so the AR and
// RoomPlan code can be checked from the Mac:
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest scan
//
// Task b109: with this argument the app takes no location and never asks for it (`RoomLocationSwitch`), so a scan
// never waits on iPadOS's question. The iPad drive (`-ipadDrive`) is the same.
//
// Modes:
//   scan            one room, then the coordinate frame and alignment checks
//   twoRooms        a second room is scanned on the same session after the first one was closed
//   cancel          a scan is cancelled
//   rescanGuard     a room with an annotation is not scanned again, a new room is created instead
//   rescan          a scanned room is scanned again in place: the old files go when the capture starts
//   scanAgainLeave  "Scan Again" on the completion screen, then Cancel: nothing may be placed
//   delayedCheck    a scan whose check could not run gets checked when "Try Again" is tapped
//   keepSession     "Done" after a scan, 30 seconds on the room screen, then "Annotate in AR":
//                   the AR session must still be active and placing must work. Then the
//                   annotation screen is opened and closed twice: the camera must keep running
//   blackScreen     rooms scanned one after the other with the annotation screen opened and
//                   closed twice in each (DeviceSelfTestCameraView.swift), -threeRounds for three
//   ownPicture      the black camera picture made on demand, and the screen's own picture
//                   checked by what the user sees (DeviceSelfTestOwnPicture.swift)
//   verifyLastScan  no scanning: reads the newest self test scan back from disk (run after a relaunch)
//   annotate        one room, then live AR annotation: two samplers, a supply vent, a measurement, a photo
//   ventOutline     one short scan, then five one-tap vent outline searches at the middle of the picture (needs a person aiming at a vent)
//   hvac            one short scan, then 60 seconds of automatic HVAC detection (DeviceSelfTestHVAC.swift)
//   scanOverlay     NEEDS A PERSON who scans. Two scans of 20 s, the outlines of sure vents over RoomPlan's
//                   view on, then off, and the two compared (DeviceSelfTestScanOverlay.swift)
//   reopenWalk      NEEDS A PERSON who holds the iPad. Scan, place a point at the cross, close
//                   annotation, walk two steps away and back, open annotation, place a point at
//                   the same spot. Both points must agree, or the second must be refused.
//                   See DeviceSelfTestWalk.swift.
//   comeBack        scan, place at the cross, end the room, wait -selfTestPauseSeconds (20), open
//                   Annotate in AR from the saved map, place at the cross again: the two must
//                   agree within 5 cm (DeviceSelfTestComeBack.swift)
//   placement       no scanning: runs the placement advisor with the on-device model on every saved room, twice
//                   per sampler type (DeviceSelfTestPlacement.swift)
//
// Optional arguments: -selfTestCaptureSeconds 8, -selfTestShiftOrigin, -selfTestControls,
// -selfTestMinimumAspectRatio 0.2 (hvac: the rectangle search with the setting before task 40),
// -selfTestVentDetector (hvac: the trained vent detector switched on for the run, task 59),
// -selfTestPauseCamera (reopenWalk only: the camera is switched off while the person walks, as
// the build did in which the shifted frame was found), -putFrameBack (switches "put the frame
// back" on, which is off otherwise), -selfTestShiftFrame (reopenWalk only, see DeviceSelfTestWalk.swift)
//
// By default the self test does nothing to the ARSession that the app itself does not do.
// With -selfTestShiftOrigin it moves the world origin one meter away from the iPad at the start
// of the capture. That makes a lost coordinate frame visible on an iPad that nobody moves.
//
// Every step prints one line that starts with "SELFTEST ". The test uses the app's own
// environment (the real project store) and drives the same ScanFlowModel that ScanFlowView's
// buttons drive, with the real ScanFlowView on screen. Its projects are named
// "Self Test <time>" and are left on the device.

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
    /// Add this argument to move the world origin one meter away from the iPad during the capture.
    static let shiftOriginArgument = "-selfTestShiftOrigin"
    static let captureSecondsKey = "selfTestCaptureSeconds"
    /// Add this argument to run the three deliberate configuration changes after the scan.
    /// They call `session.run` and `setWorldOrigin` directly, which the app never does.
    static let controlsArgument = "-selfTestControls"
    static let projectNamePrefix = "Self Test "

    enum Mode: String {
        case scan, twoRooms, cancel, rescanGuard, rescan, scanAgainLeave, delayedCheck, keepSession, verifyLastScan, annotate, hvac
        case reopenWalk, placement, blackScreen, ventOutline, ownPicture
        case comeBack, scanOverlay, confirmSheet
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
        /// The samples for the alignment check that the app took while RoomPlan was capturing.
        var samplesDuringCapture: [ScanAlignmentSample]
        /// When each group of those samples was taken: seconds since the capture was observed,
        /// and the number of samples that existed after the group.
        var sampleBatches: [(seconds: Double, countAfter: Int)]
    }

    struct FinishedScan {
        var model: ScanFlowModel
        var endState: ScanEndState
        var projectID: UUID
    }

    @ObservationIgnored let environment: AppEnvironment
    @ObservationIgnored private let mode: Mode
    private(set) var target: Target?
    /// The annotation screen the `annotate` mode drives, shown over the scan flow.
    var annotation: AnnotateModel?
    private(set) var lines: [String] = []
    /// What the person who holds the iPad should do now, shown large. Nil for nothing.
    var instruction: String?
    /// Seconds left for that, nil when no time is counted.
    var countdown: Int?
    /// Shows the camera with a cross in the middle, so the person can aim.
    var showsCamera = false

    var store: any ProjectStoring {
        environment.projectStore
    }

    /// The same gate the scan flow uses, for samples and for reading the stored result.
    var gate: ScanAlignmentGate {
        ScanAlignmentGate(
            store: store,
            sessionManager: environment.arSessionManager,
            sampler: DepthSampler(sessionManager: environment.arSessionManager)
        )
    }

    private init(mode: Mode, environment: AppEnvironment) {
        self.mode = mode
        self.environment = environment
    }

    static func requestedMode(in arguments: [String]) -> Mode? {
        guard let index = arguments.firstIndex(of: launchArgument), arguments.indices.contains(index + 1) else {
            return nil
        }
        return Mode(rawValue: arguments[index + 1])
    }

    static func requested(in arguments: [String], environment: AppEnvironment) -> DeviceSelfTest? {
        requestedMode(in: arguments).map { DeviceSelfTest(mode: $0, environment: environment) }
    }

    // MARK: - Run

    func run() async {
        emit("BEGIN mode=\(mode.rawValue)")
        emit("lidarSupported=\(ARSessionManager.isLiDARSupported)")
        emit("cameraAuthorization=\(SelfTestText.describe(AVCaptureDevice.authorizationStatus(for: .video)))")
        emit("storage \(environment.storageWarning == nil ? "onDisk" : "memoryOnly")")
        // The app keeps the screen awake while it is in front (IndoorAirMapperApp).
        UIApplication.shared.isIdleTimerDisabled = true
        let startedAt = Date()
        printMarkerReadingsOfTheMonitor()

        let failure: String?
        do {
            switch mode {
            case .scan: try await runScan()
            case .twoRooms: try await runTwoRooms()
            case .cancel: try await runCancel()
            case .rescanGuard: try await runRescanGuard()
            case .rescan: try await runRescan()
            case .scanAgainLeave: try await runScanAgainLeave()
            case .delayedCheck: try await runDelayedCheck()
            case .keepSession: try await runKeepSession()
            case .verifyLastScan: try await runVerifyLastScan()
            case .annotate: try await runAnnotate()
            case .ventOutline: try await runVentOutline()
            case .hvac: try await runHVAC()
            case .reopenWalk: try await runReopenWalk()
            case .placement: try await runPlacement()
            case .blackScreen: try await runBlackScreen()
            case .ownPicture: try await runOwnPicture()
            case .comeBack: try await runComeBack()
            case .scanOverlay: try await runScanOverlay()
            case .confirmSheet: try await runConfirmSheet()
            }
            failure = nil
        } catch let error as SelfTestFailure {
            failure = error.reason
        } catch {
            failure = SelfTestText.oneLine(String(describing: error))
        }
        instruction = nil
        countdown = nil
        showsCamera = false
        reportAppLog(since: startedAt)
        // The camera is switched off at the end so the unattended iPad does not keep it running.
        environment.hvacPipeline.stop()
        environment.arSessionManager.endRoom()
        emit(failure.map { "FAILED \($0)" } ?? "DONE")
    }

    private func runScan() async throws {
        let session = environment.arSessionManager.session
        let project = try await makeProject()
        let requestedSeconds = UserDefaults.standard.double(forKey: Self.captureSecondsKey)
        let scan = try await scanRoom(
            named: "Self Test Room",
            in: project,
            captureSeconds: requestedSeconds > 0 ? requestedSeconds : Self.captureSeconds
        )
        await reportResult(of: scan)
        if case .complete(let completion) = scan.model.phase {
            await reportSessionAfterScan(session: session, endState: scan.endState)
            await reportAlignment(of: scan, completion: completion)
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
        if ProcessInfo.processInfo.arguments.contains(Self.controlsArgument) {
            await reportControls(session: session)
        }
    }

    /// What happens in the field when a second room is scanned: the first scan flow was closed
    /// (camera off, views gone), and a new capture starts on the same ARSession.
    private func runTwoRooms() async throws {
        let session = environment.arSessionManager.session
        let project = try await makeProject()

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
        if case .complete(let completion) = second.model.phase {
            await reportSessionAfterScan(session: session, endState: second.endState)
            await reportAlignment(of: second, completion: completion)
        }
        let rooms = try await store.roomSummaries(projectID: project.id)
        emit("projectRooms count=\(rooms.count) complete=\(rooms.filter { $0.room.scanStatus == .complete }.count)")
        await reportRaycast()
    }

    /// Cancel must leave the room exactly as it was and switch the camera off.
    private func runCancel() async throws {
        let sessionManager = environment.arSessionManager
        let project = try await makeProject()
        let room = try await store.createRoom(projectID: project.id, name: "Cancelled Room")
        let model = try await startScan(of: room)
        try await Task.sleep(for: .seconds(5))

        // Task 109: no minimum time, so Finish Room is on by now (the scan isn't finished here: it's cancelled).
        emit("finishAllowedAfter5Seconds=\(model.isFinishAllowed(at: Date())) hint=\"\(model.finishHint(at: Date()) ?? "none")\"")
        model.cancel()
        emit("scanCancelled phase=\(SelfTestText.describe(model.phase))")
        try await Task.sleep(for: .seconds(3))
        let lastTimestamp = FrameSample.read(from: sessionManager.session, probeID: nil)?.timestamp
        try await Task.sleep(for: .seconds(1))
        let laterTimestamp = FrameSample.read(from: sessionManager.session, probeID: nil)?.timestamp
        let after = try await store.loadRoom(projectID: project.id, roomID: room.id)
        let geometry = try await store.loadGeometry(projectID: project.id, roomID: room.id)
        emit("afterCancel roomUnchanged=\(after == room) hasGeometry=\(geometry != nil) "
            + "cameraStopped=\(lastTimestamp == laterTimestamp) activeRoomReleased=\(sessionManager.activeRoomID == nil) "
            + "phase=\(SelfTestText.describe(model.phase))")
        await reportFiles(projectID: project.id, roomID: room.id)
    }

    // MARK: - Scanning

    func makeProject() async throws -> Project {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let project = try await store.createProject(
            ProjectDraft(name: Self.projectNamePrefix + formatter.string(from: Date()), date: Date())
        )
        emit("projectCreated name=\"\(project.name)\"")
        return project
    }

    /// Takes the scan flow off the screen, as when its full screen cover is dismissed.
    func dismissScanFlow() {
        target = nil
    }

    func present(_ model: ScanFlowModel) async throws {
        target = Target(projectID: model.projectID, roomID: model.roomID, model: model)
        // Gives SwiftUI a moment to put the scan flow on screen.
        try await Task.sleep(for: .milliseconds(500))
        emit("scanFlowPresented phase=\(SelfTestText.describe(model.phase))")
    }

    /// Shows the scan flow for the room and starts the capture through the model.
    private func startScan(of room: RoomRecord, configure: (ScanFlowModel) -> Void = { _ in }) async throws -> ScanFlowModel {
        let sessionManager = environment.arSessionManager
        emit("roomCreated scanStatus=\(room.scanStatus.rawValue)")
        let model = ScanFlowModel(projectID: room.projectID, roomID: room.id, environment: environment)
        configure(model)
        try await present(model)

        let frameBeforeStart = sessionManager.session.currentFrame?.timestamp
        await model.start()
        guard model.phase == .capturing else {
            throw SelfTestFailure("scan did not start, phase=\(SelfTestText.describe(model.phase))")
        }
        emit("scanStartRequested activeRoomMatches=\(sessionManager.activeRoomID == room.id) "
            + "placementAllowedDuringCapture=\(sessionManager.isPlacementAllowed) "
            + "lockText=\"\(sessionManager.placementBlockMessage ?? "none")\"")

        let gotFrame = await wait(upTo: 10) {
            guard let timestamp = sessionManager.session.currentFrame?.timestamp else { return false }
            return timestamp != frameBeforeStart
        }
        guard gotFrame else {
            model.cancel()
            throw SelfTestFailure("no new ARFrame arrived within 10 seconds of starting the capture")
        }
        emit("arSessionStarted")
        _ = await wait(upTo: 10) { model.captureHasStarted || model.phase != .capturing }
        guard model.phase == .capturing, model.captureHasStarted else {
            emit("roomCaptureStartNotReported")
            model.cancel()
            throw SelfTestFailure("camera supplied frames but RoomPlan did not confirm startup")
        }
        emit("roomCaptureStarted")
        return model
    }

    /// `configure` can set the DEBUG switches of the model before the capture starts.
    func scanRoom(
        named name: String,
        in project: Project,
        captureSeconds: Double,
        configure: (ScanFlowModel) -> Void = { _ in }
    ) async throws -> FinishedScan {
        let session = environment.arSessionManager.session
        let room = try await store.createRoom(projectID: project.id, name: name)
        let model = try await startScan(of: room, configure: configure)

        if ProcessInfo.processInfo.arguments.contains(Self.shiftOriginArgument) {
            // Makes a lost coordinate frame visible on an iPad that nobody moves. Without this the
            // camera sits on the world origin the whole time, and a frame that was set up again
            // at the camera would look exactly like a frame that was kept. The app itself never
            // does this, so it is off unless asked for.
            var shift = matrix_identity_float4x4
            shift.columns.3 = SIMD4<Float>(1, 0, 0, 1)
            session.setWorldOrigin(relativeTransform: shift)
            emit("worldOriginShifted meters=1.0")
        }
        let observed = try await observeCapture(session: session, model: model, seconds: captureSeconds)
        let farthest = observed.farthest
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
            samplesDuringCapture: model.samplesDuringCapture,
            sampleBatches: observed.batches
        )
        emit("beforeStop \(endState.sample?.summary ?? "noFrame")")
        emit("roomPlanConfiguration \(SelfTestText.describe(session.configuration))")

        let finishAllowed = model.isFinishAllowed(at: Date())
        // The self test finishes on its own schedule, so the short lock while the iPad finds its place is bypassed.
        model.finish(ignoringTheLock: true)
        emit("roomCaptureStopped pauseARSession=false finishButtonWasEnabled=\(finishAllowed)")
        let finished = await wait(upTo: Self.processingLimitSeconds) {
            switch model.phase {
            case .complete, .failed: return true
            case .preparing, .rescanBlocked, .guidance, .starting, .capturing, .processing, .cancelled: return false
            }
        }
        guard finished else {
            throw SelfTestFailure("no result within \(Int(Self.processingLimitSeconds)) seconds, phase=\(SelfTestText.describe(model.phase))")
        }
        emit("scanFlowFinished phase=\(SelfTestText.describe(model.phase))")
        return FinishedScan(model: model, endState: endState, projectID: project.id)
    }

    /// Returns the largest distance of the camera from the world origin during the capture,
    /// and when the app took its samples for the alignment check.
    private func observeCapture(
        session: ARSession,
        model: ScanFlowModel,
        seconds: Double
    ) async throws -> (farthest: Float, batches: [(seconds: Double, countAfter: Int)]) {
        var timestamps = Set<TimeInterval>()
        var farthest: Float = 0
        var batches: [(seconds: Double, countAfter: Int)] = []
        let start = Date()
        var nextReport = 3.0
        while Date().timeIntervalSince(start) < seconds, model.phase == .capturing {
            let sample = FrameSample.read(from: session, probeID: nil)
            if let sample {
                timestamps.insert(sample.timestamp)
                farthest = max(farthest, simd_length(sample.cameraPosition))
            }
            if model.samplesDuringCapture.count != (batches.last?.countAfter ?? 0) {
                batches.append((Date().timeIntervalSince(start), model.samplesDuringCapture.count))
            }
            if Date().timeIntervalSince(start) >= nextReport {
                nextReport += 3.0
                emit("frames=\(timestamps.count) tracking=\(sample?.trackingDetail ?? "noFrame") "
                    + "camera=\(sample.map { SelfTestText.describe($0.cameraPosition) } ?? "none") "
                    + "meshAnchors=\(sample?.meshAnchorIDs.count ?? 0) "
                    + "polledQuality=\(environment.arSessionManager.trackingQuality.rawValue) "
                    + "worldMapping=\(environment.arSessionManager.worldMappingStatusDescription) "
                    + "finishHint=\"\(model.finishHint(at: Date()) ?? "none")\"")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let vertical = model.samplesDuringCapture.filter { $0.isOnVerticalSurface == true }.count
        // A single raycast can miss, so nine points are tried.
        var candidateHits = 0
        var placingHits = 0
        for row in 1...3 {
            for column in 1...3 {
                let point = CGPoint(x: Double(column) / 4, y: Double(row) / 4)
                if case .success = environment.candidateRaycaster.candidateRaycast(normalizedImagePoint: point) {
                    candidateHits += 1
                }
                if case .success = environment.raycaster.raycast(normalizedImagePoint: point) {
                    placingHits += 1
                }
            }
        }
        emit("duringCapture candidateRaycastHits=\(candidateHits)/9 placingRaycastHits=\(placingHits)/9 "
            + "hvacPipelineRunning=\(environment.hvacPipeline.isRunning)")
        emit("captureObserved seconds=\(Int(Date().timeIntervalSince(start))) distinctFrames=\(timestamps.count) "
            + "farthestCameraDistanceFromOrigin=\(SelfTestText.describe(farthest)) "
            + "alignmentSamples=\(model.samplesDuringCapture.count) onVerticalSurfaces=\(vertical)")
        return (farthest, batches)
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
        Self.appendToFile("SELFTEST \(text)\n", mode: mode)
    }

    /// The same lines go to Documents/selftest/<mode>-<start>.log on the device, so a run is kept
    /// when the cable's console connection drops. Pulled with devicectl afterwards.
    private static var fileURL: URL?
    private static func appendToFile(_ line: String, mode: Mode) {
        if fileURL == nil {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let folder = documents.appendingPathComponent("selftest", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            fileURL = folder.appendingPathComponent("\(mode.rawValue)-\(stamp).log")
        }
        guard let url = fileURL, let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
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
}
#endif
