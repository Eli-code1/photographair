import Foundation
import IndoorAirMapperCore
import Observation
import UIKit

/// The steps of one room scan: guidance, capture, processing, and the result.
/// `ScanFlowView` draws the current phase and forwards the buttons. All decisions are made here.
@MainActor
@Observable
final class ScanFlowModel {
    enum Phase: Equatable {
        /// Looking up whether the room may be scanned.
        case preparing
        /// The room has annotations, so it must not be scanned again in place.
        case rescanBlocked
        case guidance
        /// Start was tapped. The camera permission is checked and the capture view is put on screen.
        case starting
        case capturing
        case processing
        case complete(ScanCompletion)
        case failed(message: String)
        /// The user cancelled the capture. The flow is over and the room is unchanged.
        case cancelled
    }

    struct ScanCompletion: Equatable {
        /// Shown on the completion screen. The scan is saved, but the user should know about these.
        var warnings: [String]
        /// Nil when the check does not apply (simulated capture).
        var alignment: ScanAlignmentResult?

        /// True while nothing may be placed because the room model may not line up.
        var blocksPlacement: Bool {
            alignment?.verdict == .suspect
        }
    }

    /// How long the capture waits for its view to be on screen before it starts anyway.
    static let captureViewTimeout: Duration = .seconds(3)

    static let rescanBlockedMessage = "This room already has annotations. A new scan would use a different "
        + "coordinate frame, so they would no longer line up. Scan it as a new room instead."

    static let alignmentSuspectMessage = "The room model may not line up with the camera view. Annotations placed "
        + "now could be in the wrong place. Scan the room again, moving slowly for at least 15 seconds."

    static let alignmentUnknownNote = "The app could not check whether the room model lines up with the camera view."

    /// Spec §134: the room is kept even though the model file is missing.
    static let modelFileWarning = "The 3D model file (room.usdz) could not be created. "
        + "The room scan is still saved and can be reviewed and annotated.\n\n"
        + "To get the model file, scan the room again later."

    /// RoomPlan returns an empty room without an error when it saw too little, for example when
    /// the iPad was not moved. The user must not be left thinking the walls were captured.
    static let emptyScanWarning = "No walls or floor were found in this scan.\n\n"
        + "Scan the room again and walk around the whole room."

    let projectID: UUID
    /// The room being scanned. Changes when the user chooses "Scan as New Room".
    private(set) var roomID: UUID
    let searchesForHVAC: Bool

    private(set) var phase: Phase
    /// When the running capture started. Drives the "Keep scanning" hint.
    private(set) var captureStartedAt: Date?
    /// Details of the last save, for diagnostics.
    private(set) var lastSummary: ScanSaveSummary?

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let sessionManager: ARSessionManager
    @ObservationIgnored private let raycaster: any Raycasting
    @ObservationIgnored private let hvacPipeline: HVACDetectionPipeline
    @ObservationIgnored private let makeCaptureService: () -> (any RoomCapturing)?
    /// One capture service per capture. A finished or cancelled one cannot be started again.
    @ObservationIgnored private var captureService: (any RoomCapturing)?
    @ObservationIgnored private var resultTask: Task<Void, Never>?

    /// `makeCaptureService` returns nil on a device that cannot scan. The flow then shows only
    /// the unsupported device message (spec §8: no silent fake LiDAR mode).
    init(
        projectID: UUID,
        roomID: UUID,
        store: any ProjectStoring,
        sessionManager: ARSessionManager,
        raycaster: any Raycasting,
        hvacPipeline: HVACDetectionPipeline,
        searchesForHVAC: Bool,
        makeCaptureService: @escaping () -> (any RoomCapturing)?
    ) {
        self.projectID = projectID
        self.roomID = roomID
        self.store = store
        self.sessionManager = sessionManager
        self.raycaster = raycaster
        self.hvacPipeline = hvacPipeline
        self.searchesForHVAC = searchesForHVAC
        self.makeCaptureService = makeCaptureService
        captureService = makeCaptureService()
        phase = captureService == nil ? .failed(message: Self.message(for: ScanError.unsupportedDevice)) : .preparing
    }

    /// The model every caller uses: services from the app environment, capture service for this device.
    convenience init(projectID: UUID, roomID: UUID, environment: AppEnvironment) {
        let sessionManager = environment.arSessionManager
        let isLiDARSupported = environment.isLiDARSupported
        self.init(
            projectID: projectID,
            roomID: roomID,
            store: environment.projectStore,
            sessionManager: sessionManager,
            raycaster: environment.raycaster,
            hvacPipeline: environment.hvacPipeline,
            searchesForHVAC: environment.featureFlags.automaticHVACDetection,
            makeCaptureService: {
                Self.makeCaptureService(
                    isLiDARSupported: isLiDARSupported,
                    launchArguments: ProcessInfo.processInfo.arguments,
                    sessionManager: sessionManager
                )
            }
        )
    }

    /// Picks the capture service for this device and launch.
    static func makeCaptureService(
        isLiDARSupported: Bool,
        launchArguments: [String],
        sessionManager: ARSessionManager
    ) -> (any RoomCapturing)? {
        if isLiDARSupported {
            return RoomCaptureService(sessionManager: sessionManager)
        }
        if launchArguments.contains(MockRoomCaptureService.launchArgument) {
            return MockRoomCaptureService()
        }
        return nil
    }

    /// The live capture view, while there is one to show.
    var captureView: UIView? {
        switch phase {
        case .capturing, .processing:
            return captureService?.captureView
        case .starting:
            return captureService?.captureView
        case .preparing, .rescanBlocked, .guidance, .complete, .failed, .cancelled:
            return nil
        }
    }

    /// True once RoomPlan has reported that the capture is really running.
    var captureHasStarted: Bool {
        captureService?.hasStarted ?? false
    }

    // MARK: - Actions

    /// Decides whether this room may be scanned. Safe to call more than once.
    func prepare() async {
        guard phase == .preparing else { return }
        do {
            let annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
            guard phase == .preparing else { return }
            phase = ScanRules.canRescanInPlace(annotations: annotations) ? .guidance : .rescanBlocked
        } catch {
            fail(with: error)
        }
    }

    /// Creates "<name> (rescan)" in the same project and scans that room instead.
    /// The annotated room and its annotations stay exactly as they are.
    func scanAsNewRoom() async {
        guard phase == .rescanBlocked else { return }
        do {
            let original = try await store.loadRoom(projectID: projectID, roomID: roomID)
            let room = try await store.createRoom(projectID: projectID, name: ScanRules.rescanRoomName(for: original.name))
            guard phase == .rescanBlocked else { return }
            roomID = room.id
            phase = .guidance
            AppLog.scan.info("Created a new room for the rescan of an annotated room")
        } catch {
            fail(with: error)
        }
    }

    /// From the completion screen, when the room model did not line up. The room was scanned a
    /// moment ago and has no annotations yet, so it is scanned again in place.
    func scanAgain() {
        guard case .complete = phase else { return }
        hvacPipeline.stop()
        sessionManager.setPlacementBlock(message: nil)
        captureService = makeCaptureService()
        lastSummary = nil
        phase = captureService == nil ? .failed(message: Self.message(for: ScanError.unsupportedDevice)) : .guidance
    }

    func start() async {
        await prepare()
        guard phase == .guidance, let captureService else { return }
        // Set before the first wait, so a second tap on Start finds nothing to start.
        phase = .starting
        guard await CameraPermission.ensureGranted() else {
            fail(with: ScanError.cameraPermissionDenied)
            return
        }
        // RoomPlan is started only once its view is in the window at its real size.
        // The view shows the capture view as soon as the phase is `starting`.
        await waitUntilOnScreen(captureService.captureView)
        guard phase == .starting else { return }

        sessionManager.beginRoom(roomID)
        captureService.startCapture()
        if searchesForHVAC {
            hvacPipeline.start(projectID: projectID, roomID: roomID)
        }
        captureStartedAt = Date()
        phase = .capturing

        resultTask = Task { [weak self] in
            do {
                let result = try await captureService.result()
                await self?.save(result)
            } catch is CancellationError {
                // Cancelled by the user. `cancel()` already put everything back.
            } catch {
                self?.fail(with: error)
            }
        }
    }

    private func waitUntilOnScreen(_ view: UIView) async {
        let deadline = ContinuousClock.now + Self.captureViewTimeout
        while ContinuousClock.now < deadline {
            if view.window != nil, view.bounds.width > 0, view.bounds.height > 0 {
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        AppLog.scan.notice("The capture view was not on screen in time. The capture starts anyway.")
    }

    /// True once the capture has run for the minimum time (`ScanRules.minimumCaptureSeconds`).
    func isFinishAllowed(at date: Date) -> Bool {
        guard phase == .capturing, let captureStartedAt else { return false }
        return ScanRules.isFinishAllowed(elapsedSeconds: date.timeIntervalSince(captureStartedAt))
    }

    /// "Keep scanning: 8 s" while "Finish Room" is still disabled.
    func finishHint(at date: Date) -> String? {
        guard phase == .capturing, let captureStartedAt else { return nil }
        return ScanRules.finishHint(elapsedSeconds: date.timeIntervalSince(captureStartedAt))
    }

    /// `ignoringMinimumDuration` exists for the device self test, which measures short scans on purpose.
    func finish(ignoringMinimumDuration: Bool = false) {
        guard phase == .capturing else { return }
        guard ignoringMinimumDuration || isFinishAllowed(at: Date()) else { return }
        phase = .processing
        // The marker must be in the session before RoomPlan stops, so ARKit carries it along
        // when the configuration changes afterwards.
        sessionManager.markScanFrame()
        captureService?.finishCapture()
    }

    /// Leaves the room exactly as it was before the scan started. Only a running capture can be
    /// cancelled: once "Finish Room" was tapped the files of the scan are being saved.
    func cancel() {
        switch phase {
        case .capturing:
            captureService?.cancelCapture()
            resultTask?.cancel()
            releaseSession()
            phase = .cancelled
        case .starting:
            // Nothing was started yet. `start()` sees the phase and stops.
            phase = .cancelled
        case .preparing, .rescanBlocked, .guidance, .processing, .complete, .failed, .cancelled:
            break
        }
    }

    /// "Continue Anyway" on a scan whose room model may not line up. The choice is recorded in
    /// scan-alignment.json, so everyone who reads the room or an export can see it.
    func continueAnyway() async {
        guard case .complete(let completion) = phase, completion.blocksPlacement, let result = completion.alignment else { return }
        await saveAlignment(result, userOverride: true)
        sessionManager.setPlacementBlock(message: nil)
        AppLog.scan.notice("The user continued with a scan whose room model may not line up")
    }

    /// Called when the user leaves the completion screen without going on to annotation.
    /// The camera is switched off, but the room keeps the coordinate frame, so annotation can
    /// resume the same session later.
    func closeAfterCompletion() {
        guard case .complete = phase else { return }
        hvacPipeline.stop()
        sessionManager.pause()
    }

    // MARK: - Result handling

    private func save(_ result: RoomCaptureResult) async {
        guard phase == .capturing || phase == .processing else { return }
        if phase == .capturing {
            // RoomPlan ended the capture by itself, for example because the scanned area got too
            // large. "Finish Room" was never tapped, so the frame of the scan is marked here.
            // Saving takes long enough for ARKit to take the marker in before the configuration changes.
            sessionManager.markScanFrame()
        }
        phase = .processing
        do {
            let saver = ScanResultSaver(store: store)
            let summary = try await saver.save(result, projectID: projectID, roomID: roomID, capturedAt: Date())
            guard phase == .processing else { return }
            lastSummary = summary
            sessionManager.runAnnotationConfiguration()
            let frameKept = await sessionManager.waitForWorldFrame()
            guard phase == .processing else { return }
            var warnings = Self.warnings(for: summary)
            let alignment = frameKept ? await checkAlignment(of: summary) : nil
            guard phase == .processing else { return }
            if alignment?.verdict == .suspect {
                sessionManager.setPlacementBlock(message: Self.alignmentSuspectMessage)
            }
            if !frameKept {
                // The scan itself is saved. The camera is switched off, but the room keeps its
                // marker, so a later attempt to continue the session can still succeed.
                warnings.append(ARSessionManager.worldFrameLostMessage)
                hvacPipeline.stop()
                sessionManager.pause()
            }
            phase = .complete(ScanCompletion(warnings: warnings, alignment: alignment))
            AppLog.scan.info("Room scan saved with \(summary.geometry.surfaces.count, privacy: .public) surfaces and \(summary.geometry.objects.count, privacy: .public) objects")
        } catch {
            fail(with: error)
        }
    }

    /// Raycasts through a grid of points across the camera image and compares the hits with the
    /// room model that was just saved. The hits come from ARKit (LiDAR depth, planes, mesh),
    /// never from RoomPlan, so the two sides of the comparison are independent. The result is stored next to the room. A failure to store
    /// it is logged and does not fail the scan.
    private func checkAlignment(of summary: ScanSaveSummary) async -> ScanAlignmentResult? {
        guard summary.geometry.source == .roomPlan else { return nil }
        let result = ScanAlignmentCheck.evaluate(hits: Self.sampleHits(using: raycaster), geometry: summary.geometry)
        AppLog.scan.info("Scan alignment: \(result.verdict.rawValue, privacy: .public), \(result.agreeingCount, privacy: .public) of \(result.sampleCount, privacy: .public) hits agree")
        await saveAlignment(result, userOverride: false)
        return result
    }

    private func saveAlignment(_ result: ScanAlignmentResult, userOverride: Bool) async {
        do {
            let document = ScanAlignmentDocument(roomID: roomID, checkedAt: Date(), result: result, userOverride: userOverride)
            let data = try JSONCoding.encoder().encode(document)
            try await store.saveArtifact(data, kind: .scanAlignment, projectID: projectID, roomID: roomID)
        } catch {
            AppLog.scan.error("scan-alignment.json could not be saved: \(String(describing: error), privacy: .public)")
        }
    }

    /// 7 by 7 points, leaving out the outer eighth of the image where raycasts miss most often.
    static func sampleHits(using raycaster: any Raycasting) -> [SIMD3<Float>] {
        var hits: [SIMD3<Float>] = []
        for row in 1...7 {
            for column in 1...7 {
                let point = CGPoint(x: Double(column) / 8, y: Double(row) / 8)
                if case .success(let hit) = raycaster.raycast(normalizedImagePoint: point) {
                    hits.append(hit.position)
                }
            }
        }
        return hits
    }

    private func fail(with error: any Error) {
        AppLog.scan.error("Room scan failed: \(String(describing: error), privacy: .public)")
        if phase == .capturing || phase == .processing {
            releaseSession()
        }
        phase = .failed(message: Self.message(for: error))
    }

    private func releaseSession() {
        hvacPipeline.stop()
        sessionManager.endRoom()
    }

    static func warnings(for summary: ScanSaveSummary) -> [String] {
        var warnings: [String] = []
        if summary.geometry.surfaces.isEmpty {
            warnings.append(emptyScanWarning)
        }
        if summary.modelFileFailed {
            warnings.append(modelFileWarning)
        }
        return warnings
    }

    static func message(for error: any Error) -> String {
        if let described = (error as? any LocalizedError)?.errorDescription {
            return described
        }
        return ScanError.roomProcessingFailed(reason: "an unexpected error happened").errorDescription
            ?? "The room scan could not be processed.\n\nTry scanning the room again."
    }
}
