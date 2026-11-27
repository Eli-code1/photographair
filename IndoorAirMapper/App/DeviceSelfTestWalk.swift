#if DEBUG
// Debug builds only. The walk test of the device self test:
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest reopenWalk
//
// It needs a person who holds the iPad and follows the text on the screen. It repeats what
// was done in the field when two positions of the same sampler came out 1.247 m apart: a point
// is placed, the annotation screen is closed, the person walks away and comes back, the
// annotation screen is opened, and a point is placed at the same spot.
//
// Expected: the two positions are less than 5 cm apart, or the second placement is refused.
//
// The annotation screen itself belongs to another part of the app. This test calls the
// functions of the session that its buttons call: `runAnnotationConfiguration()` and
// `RoomSessionController.prepareForPlacing` to open, `RoomSessionController.handle(.annotationClosed)`
// and `ARSessionManager.pause()` to close, `Raycasting.raycastFromScreenCenter()` to place.
//
// With -putFrameBack the app may put the frame back onto the room model when a position check
// finds it off. That is switched off otherwise (`FrameCorrectionFeature`).
//
// With -selfTestShiftFrame (together with -putFrameBack) the test moves the frame by a known
// 0.30 m and 5 degrees while the person walks. The correction that comes back must be the
// opposite: that is the measurement that `setWorldOrigin` with a turn does what the package
// expects of it.
//
// With -selfTestPauseCamera the camera is really switched off while the person walks. The app
// itself no longer does that while the user stays in the room. The argument shows what the
// app does when it happens anyway: the frame must come back as unverified, and the position
// must be confirmed against the real room before the second point can be placed.

import ARKit
import IndoorAirMapperCore
import RealityKit
import SwiftUI

extension DeviceSelfTest {
    static let pauseCameraArgument = "-selfTestPauseCamera"
    static let shiftFrameArgument = "-selfTestShiftFrame"
    static let knownShiftMeters: Float = 0.30
    static let knownTurnDegrees: Float = 5
    static let aimSeconds = 10
    static let walkSeconds = 20
    static let walkInstruction = "Walk two steps away and come back, then aim at the same spot"

    func runReopenWalk() async throws {
        let manager = environment.arSessionManager
        let controller = RoomSessionController(environment: environment)
        let pausesCamera = ProcessInfo.processInfo.arguments.contains(Self.pauseCameraArgument)
        let shiftsFrame = ProcessInfo.processInfo.arguments.contains(Self.shiftFrameArgument)
        emit("walkTest pausesCamera=\(pausesCamera) shiftsFrame=\(shiftsFrame) putsFrameBack=\(manager.putsFrameBack) "
            + "toleranceMeters=\(FrameVerificationRules.walkTestToleranceMeters)")

        // 1. Scan.
        instruction = "Scan the room. Point the iPad at walls on two sides and at the floor."
        let project = try await makeProject()
        let requestedSeconds = UserDefaults.standard.double(forKey: Self.captureSecondsKey)
        let scan = try await scanRoom(
            named: "Walk Test Room",
            in: project,
            captureSeconds: requestedSeconds > 0 ? requestedSeconds : Self.captureSeconds
        )
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("the scan did not complete")
        }
        let roomID = scan.model.roomID
        let result = completion.alignment?.result
        emit("afterScan verdict=\(completion.verdict?.rawValue ?? "notSaved") reason=\(result?.reason?.rawValue ?? "none") "
            + "sources=\"\(result?.sourceDescription ?? "no samples")\" "
            + "walls=\(SelfTestText.describe(result?.agreeingCount))/\(SelfTestText.describe(result?.sampleCount)) "
            + "wallDirections=\(SelfTestText.describe(result?.wallDirectionCount)) "
            + "floorSamples=\(SelfTestText.describe(result?.floorSampleCount)) "
            + "floorOffsetMeters=\(result?.floorOffsetMeters.map { String(format: "%.3f", $0) } ?? "none")")
        if let result {
            for line in ScanAlignmentDirectionLines.lines(of: result, judgedBy: .ofToday) {
                emit("afterScan direction \(line)")
            }
        }
        reportFrame("afterScan", roomID: roomID)
        if completion.placementBlockMessage != nil {
            // The alignment of the scan is not what this mode is about. The choice is recorded
            // the way the button records it, and the line above says what the check found.
            let unlocked = await scan.model.recordChoiceToContinue()
            emit("choiceToContinue unlocked=\(unlocked)")
        }
        scan.model.closeAfterCompletion()
        dismissScanFlow()
        showsCamera = true

        // 2. Point 1.
        await count(down: Self.aimSeconds, showing: "Aim the cross at a fixed spot, for example a corner of a table, and hold still")
        let first = await openAndPlace(point: 1, projectID: project.id, roomID: roomID, controller: controller)

        // 3. Close the annotation screen.
        controller.handle(.annotationClosed, roomID: roomID)
        manager.pause()
        if pausesCamera {
            manager.debugSwitchCameraOffKeepingRoom()
        }
        if shiftsFrame {
            var change = simd_float4x4(simd_quatf(angle: Self.knownTurnDegrees * .pi / 180, axis: SIMD3(0, 1, 0)))
            change.columns.3 = SIMD4(Self.knownShiftMeters, 0, 0, 1)
            let moved = manager.debugShiftFrame(by: change)
            emit("frameShifted done=\(moved) metersAlongX=\(Self.knownShiftMeters) turnDegrees=\(Self.knownTurnDegrees) "
                + "expectedCorrection=\"a turn of about \(Self.knownTurnDegrees) degrees and a shift of about \(Self.knownShiftMeters) m near the origin of the scan\"")
        }
        reportFrame("annotationClosed", roomID: roomID)

        // 4. Walk.
        await count(down: Self.walkSeconds, showing: Self.walkInstruction) { [self] secondsLeft in
            if secondsLeft % 5 == 0 {
                reportFrame("walking secondsLeft=\(secondsLeft)", roomID: roomID)
            }
        }

        // 5. Open again and place point 2.
        let second = await openAndPlace(point: 2, projectID: project.id, roomID: roomID, controller: controller)

        // 6. Verdict.
        instruction = "Done. You can put the iPad down."
        let distance = first.flatMap { one in second.map { Double(simd_distance(one, $0)) } }
        emit("positions point1=\(first.map(SelfTestText.describe) ?? "refused") point2=\(second.map(SelfTestText.describe) ?? "refused") "
            + "distanceMeters=\(distance.map { String(format: "%.3f", $0) } ?? "none")")
        if let first, let second {
            let apart = second - first
            emit("difference horizontalMeters=\(String(format: "%.3f", simd_length(SIMD2(apart.x, apart.z)))) "
                + "verticalMeters=\(String(format: "%.3f", apart.y))")
        }
        guard first != nil else {
            throw SelfTestFailure("point 1 could not be placed, so the test says nothing. Run it again")
        }
        let passes = FrameVerificationRules.walkTestPasses(distanceMeters: distance, secondPlacementWasRefused: second == nil)
        emit("walkTestVerdict \(passes ? "PASS" : "FAIL") "
            + "meaning=\"\(second == nil ? "the second placement was refused" : "both points were placed")\"")
        if !passes {
            throw SelfTestFailure("the same spot came out \(distance.map { String(format: "%.3f", $0) } ?? "?") m apart")
        }
    }

    /// What the annotation screen does when it opens, and what its placing button does.
    /// Returns the position, nil when placing was refused.
    private func openAndPlace(point: Int, projectID: UUID, roomID: UUID, controller: RoomSessionController) async -> SIMD3<Float>? {
        let manager = environment.arSessionManager
        instruction = "Keep aiming at the spot. If asked, look around slowly at the walls and the floor, then aim again."
        manager.runAnnotationConfiguration()
        reportFrame("point\(point) opening", roomID: roomID)
        let needsConfirmation = await waitUntilRestored() == .unverified
        let message = await controller.prepareForPlacing(projectID: projectID, roomID: roomID)
        if needsConfirmation {
            let check = manager.lastFrameVerification
            emit("point\(point) reVerification outcome=\(manager.lastFrameVerificationOutcome?.rawValue ?? "notRun") "
                + "sources=\"\(check?.sourceDescription ?? "no samples")\" "
                + "verdict=\(check?.verdict.rawValue ?? "notRun") reason=\(check?.reason?.rawValue ?? "none") "
                + "walls=\(SelfTestText.describe(check?.agreeingCount))/\(SelfTestText.describe(check?.sampleCount)) "
                + "wallDirections=\(SelfTestText.describe(check?.wallDirectionCount)) "
                + "floorSamples=\(SelfTestText.describe(check?.floorSampleCount)) "
                + "floorOffsetMeters=\(check?.floorOffsetMeters.map { String(format: "%.3f", $0) } ?? "none")")
            if let check, let rule = manager.lastFrameVerificationRule {
                for line in ScanAlignmentDirectionLines.lines(of: check, judgedBy: rule) {
                    emit("point\(point) reVerification direction \(line)")
                }
            }
            if manager.frameCorrections.isEmpty {
                emit("point\(point) framePutBack none putsFrameBack=\(manager.putsFrameBack)")
            }
            emit("point\(point) frameCorrectionsTakenBack=\(manager.frameCorrectionsTakenBack)")
            for correction in manager.frameCorrections {
                emit("point\(point) framePutBack \"\(correction.recordLine)\" shift=\(SelfTestText.describe(correction.shift)) "
                    + "turnDegrees=\(String(format: "%.2f", correction.yawDegrees))")
            }
            // The person looked around for the check. Time to aim again.
            await count(down: Self.aimSeconds, showing: "Aim the cross at the same spot again and hold still")
        } else {
            emit("point\(point) reVerification notNeeded")
        }
        reportFrame("point\(point) opened text=\"\(SelfTestText.oneLine(message ?? "none"))\"", roomID: roomID)

        var refusal = "notTried"
        for _ in 1...5 {
            switch environment.raycaster.raycastFromScreenCenter() {
            case .success(let hit):
                emit("point\(point) placed position=\(SelfTestText.describe(hit.position)) tracking=\(hit.trackingQuality.rawValue)")
                return hit.position
            case .failure(let error):
                refusal = String(describing: error)
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        emit("point\(point) refused reason=\(refusal) placementAllowed=\(manager.isPlacementAllowed)")
        return nil
    }

    private func waitUntilRestored() async -> WorldFrameState {
        let manager = environment.arSessionManager
        _ = await wait(upTo: WorldFrameConstants.restoreTimeLimitSeconds + 2) { manager.worldFrameState != .restoring }
        return manager.worldFrameState
    }

    private func reportFrame(_ label: String, roomID: UUID) {
        let manager = environment.arSessionManager
        // Review minor 1 of task 114: off where the keeper expects the marker, so the known shift reads about 0.
        let marker = manager.markerOffWhereTheKeeperExpectsIt
        let camera = FrameSample.read(from: manager.session, probeID: nil)
        emit("\(label) worldFrameState=\(manager.worldFrameState.rawValue) isFrameVerified=\(manager.isFrameVerified(for: roomID)) "
            + "placementAllowed=\(manager.isPlacementAllowed) givenUp=\(manager.hasGivenUpOnFrame) "
            + "cameraPoseAvailable=\(manager.verifiedCameraTransform(for: roomID) != nil) "
            + "tracking=\(camera?.trackingDetail ?? "noFrame") camera=\(camera.map { SelfTestText.describe($0.cameraPosition) } ?? "none") "
            + "markerMillimeters=\(marker.map { String(format: "%.2f", $0.positionMeters * 1000) } ?? "none")")
    }

    private func count(down seconds: Int, showing text: String, everySecond: (Int) -> Void = { _ in }) async {
        instruction = text
        emit("instruction seconds=\(seconds) text=\"\(text)\"")
        for left in stride(from: seconds, to: 0, by: -1) {
            countdown = left
            everySecond(left)
            try? await Task.sleep(for: .seconds(1))
        }
        countdown = nil
    }
}

/// The camera of the shared session with a cross in the middle, where the self test places.
struct SelfTestCameraView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        ZStack {
            SelfTestARView(session: environment.arSessionManager.session)
                .ignoresSafeArea()
            Image(systemName: "plus")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.yellow)
                .shadow(radius: 2)
        }
    }
}

private struct SelfTestARView: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // Rule 3 of docs/AR-SESSION-RULES.md: the view must never run a configuration of its own.
        view.automaticallyConfigureSession = false
        view.session = session
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {}
}

struct SelfTestInstructionView: View {
    let text: String
    let countdown: Int?

    var body: some View {
        VStack(spacing: 8) {
            Text(text)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 64, weight: .bold).monospacedDigit())
            }
        }
        .padding(16)
        .frame(maxWidth: 640)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
        .foregroundStyle(.white)
        .padding(.top, 24)
    }
}
#endif
