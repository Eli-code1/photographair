import ARKit
import Foundation
import IndoorAirMapperCore
import RoomPlan
import UIKit

/// Runs one RoomPlan capture on the shared ARSession.
@MainActor
final class RoomCaptureService: RoomCapturing {
    /// How long RoomPlan may take to process a finished scan before the scan is reported as failed.
    /// Processing a large room takes a few seconds. Without a limit a lost callback would leave
    /// the user on the processing screen forever.
    static let processingTimeout: Duration = .seconds(90)

    private let roomCaptureView: RoomCaptureView
    private let coordinator: RoomCaptureCoordinator
    private let outcome = RoomCaptureOutcomeBox()
    private var eventTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var rawData: CapturedRoomData?
    private(set) var hasStarted = false

    init(sessionManager: ARSessionManager) {
        let (events, continuation) = AsyncStream.makeStream(of: RoomCaptureEvent.self)
        coordinator = RoomCaptureCoordinator(continuation: continuation)

        // RoomPlan and annotations must share the same ARSession. Letting RoomCaptureView create
        // its own session here would give the room geometry a different world coordinate frame
        // than the annotations placed afterwards.
        roomCaptureView = RoomCaptureView(frame: .zero, arSession: sessionManager.session)
        roomCaptureView.delegate = coordinator
        captureSession?.delegate = coordinator

        eventTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    deinit {
        AppLog.record("scan", "RoomCaptureService released (its RoomCaptureView goes with it)")
    }

    var captureView: UIView {
        roomCaptureView
    }

    /// `RoomCaptureView.captureSession` is declared implicitly unwrapped. It is read as an optional
    /// so a missing session becomes a handled failure instead of a crash (spec §93).
    private var captureSession: RoomCaptureSession? {
        roomCaptureView.captureSession
    }

    func startCapture() {
        guard let captureSession else {
            outcome.resolve(.failure(ScanError.roomProcessingFailed(reason: "the room scanner could not be started")))
            return
        }
        captureSession.run(configuration: RoomCaptureSession.Configuration())
        AppLog.record("scan", "RoomPlan run requested")
        AppLog.scan.info("RoomPlan capture requested")
    }

    func finishCapture() {
        // pauseARSession is false so the ARSession keeps tracking. The annotation configuration
        // is started on the same session afterwards, which keeps the world origin of the scan (spec §18).
        captureSession?.stop(pauseARSession: false)
        AppLog.record("scan", "RoomPlan stop(pauseARSession: false)")
        AppLog.scan.info("RoomPlan capture stopped, ARSession kept running")
        startProcessingTimeout()
    }

    func cancelCapture() {
        coordinator.cancel()
        captureSession?.stop(pauseARSession: true)
        AppLog.record("scan", "RoomPlan stop(pauseARSession: true) for cancel")
        timeoutTask?.cancel()
        outcome.resolve(.failure(CancellationError()))
        AppLog.scan.info("RoomPlan capture cancelled")
    }

    func result() async throws -> RoomCaptureResult {
        try await outcome.value()
    }

    // MARK: - Events

    private func handle(_ event: RoomCaptureEvent) {
        AppLog.record("scan", "RoomPlan event \(String(describing: event).prefix(24)) viewInWindow=\(roomCaptureView.window != nil)")
        switch event {
        case .started:
            hasStarted = true
            AppLog.scan.info("RoomPlan capture started")
        case .ended(let error):
            if let error {
                // The matching failure arrives through captureView(shouldPresent:error:) as well.
                // It is resolved here too, in case the view callback does not come.
                resolve(.failure(Self.scanError(from: error)))
            } else {
                AppLog.scan.info("RoomPlan capture ended, waiting for the processed room")
            }
        case .rawDataReady(let data):
            rawData = data
        case .processed(let room):
            resolve(.success(.roomPlan(room: room, rawData: rawData)))
        case .failed(let error):
            resolve(.failure(Self.scanError(from: error)))
        }
    }

    private func resolve(_ newOutcome: Result<RoomCaptureResult, any Error>) {
        timeoutTask?.cancel()
        if case .failure(let error) = newOutcome, !outcome.isResolved {
            AppLog.scan.error("RoomPlan capture failed: \(String(describing: error), privacy: .public)")
        }
        outcome.resolve(newOutcome)
    }

    private func startProcessingTimeout() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.processingTimeout)
            guard !Task.isCancelled else { return }
            self?.resolve(.failure(ScanError.roomProcessingFailed(reason: "the room scanner did not return a result")))
        }
    }

    // MARK: - Error mapping

    /// Turns RoomPlan's errors into the app's scan errors, with reasons in plain words.
    static func scanError(from error: any Error) -> ScanError {
        if let captureError = error as? RoomCaptureSession.CaptureError {
            switch captureError {
            case .worldTrackingFailure:
                return .trackingFailed
            case .deviceNotSupported:
                return .unsupportedDevice
            case .exceedSceneSizeLimit:
                return .roomProcessingFailed(reason: "the scanned area was too large")
            case .deviceTooHot:
                return .roomProcessingFailed(reason: "the iPad was too hot to keep scanning")
            case .invalidARConfiguration, .internalError:
                return .roomProcessingFailed(reason: "the room scanner reported an internal error")
            @unknown default:
                return .roomProcessingFailed(reason: captureError.localizedDescription)
            }
        }
        if let buildError = error as? RoomBuilder.BuildError {
            switch buildError {
            case .insufficientInput:
                return .roomProcessingFailed(reason: "not enough of the room was scanned")
            case .exceedSceneSizeLimit:
                return .roomProcessingFailed(reason: "the scanned area was too large")
            case .deviceNotSupported:
                return .unsupportedDevice
            case .invalidInput, .internalError:
                return .roomProcessingFailed(reason: "the room scanner reported an internal error")
            @unknown default:
                return .roomProcessingFailed(reason: buildError.localizedDescription)
            }
        }
        if let scanError = error as? ScanError {
            return scanError
        }
        return .roomProcessingFailed(reason: error.localizedDescription)
    }
}
