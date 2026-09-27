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
        case guidance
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
    }

    /// Spec §134: the room is kept even though the model file is missing.
    static let modelFileWarning = "The 3D model file (room.usdz) could not be created. "
        + "The room scan is still saved and can be reviewed and annotated.\n\n"
        + "To get the model file, scan the room again later."

    /// RoomPlan returns an empty room without an error when it saw too little, for example when
    /// the iPad was not moved. The user must not be left thinking the walls were captured.
    static let emptyScanWarning = "No walls or floor were found in this scan.\n\n"
        + "Scan the room again and walk around the whole room."

    let projectID: UUID
    let roomID: UUID
    let searchesForHVAC: Bool

    private(set) var phase: Phase
    /// Details of the last save, for diagnostics.
    private(set) var lastSummary: ScanSaveSummary?

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let sessionManager: ARSessionManager
    @ObservationIgnored private let hvacPipeline: HVACDetectionPipeline
    @ObservationIgnored private let captureService: (any RoomCapturing)?
    @ObservationIgnored private var resultTask: Task<Void, Never>?

    /// `captureService` is nil on a device that cannot scan. The flow then shows only the
    /// unsupported device message (spec §8: no silent fake LiDAR mode).
    init(
        projectID: UUID,
        roomID: UUID,
        store: any ProjectStoring,
        sessionManager: ARSessionManager,
        hvacPipeline: HVACDetectionPipeline,
        searchesForHVAC: Bool,
        captureService: (any RoomCapturing)?
    ) {
        self.projectID = projectID
        self.roomID = roomID
        self.store = store
        self.sessionManager = sessionManager
        self.hvacPipeline = hvacPipeline
        self.searchesForHVAC = searchesForHVAC
        self.captureService = captureService
        phase = captureService == nil ? .failed(message: Self.message(for: ScanError.unsupportedDevice)) : .guidance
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
        case .guidance, .complete, .failed, .cancelled:
            return nil
        }
    }

    /// True once RoomPlan has reported that the capture is really running.
    var captureHasStarted: Bool {
        captureService?.hasStarted ?? false
    }

    // MARK: - Actions

    func start() async {
        guard phase == .guidance, let captureService else { return }
        guard await CameraPermission.ensureGranted() else {
            fail(with: ScanError.cameraPermissionDenied)
            return
        }
        // The user may have cancelled while the permission question was on screen.
        guard phase == .guidance else { return }

        sessionManager.beginRoom(roomID)
        captureService.startCapture()
        if searchesForHVAC {
            hvacPipeline.start(projectID: projectID, roomID: roomID)
        }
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

    func finish() {
        guard phase == .capturing else { return }
        phase = .processing
        // The marker must be in the session before RoomPlan stops, so ARKit carries it along
        // when the configuration changes afterwards.
        sessionManager.markScanFrame()
        captureService?.finishCapture()
    }

    /// Leaves the room exactly as it was before the scan started. Only a running capture can be
    /// cancelled: once "Finish Room" was tapped the files of the scan are being saved.
    func cancel() {
        guard phase == .capturing else { return }
        captureService?.cancelCapture()
        resultTask?.cancel()
        releaseSession()
        phase = .cancelled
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
        // RoomPlan can end a capture by itself, for example when the scanned area gets too large.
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
            if !frameKept {
                // The scan itself is saved. The camera is switched off, but the room keeps its
                // marker, so a later attempt to continue the session can still succeed.
                warnings.append(ARSessionManager.worldFrameLostMessage)
                hvacPipeline.stop()
                sessionManager.pause()
            }
            phase = .complete(ScanCompletion(warnings: warnings))
            AppLog.scan.info("Room scan saved with \(summary.geometry.surfaces.count, privacy: .public) surfaces and \(summary.geometry.objects.count, privacy: .public) objects")
        } catch {
            fail(with: error)
        }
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
