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
    static let processingTimeout: Duration = .seconds(RoomProcessingWatchdog.waitSeconds)

    private let roomCaptureView: RoomCaptureView
    private let coordinator: RoomCaptureCoordinator
    private let outcome = RoomCaptureOutcomeBox()
    private var eventTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    /// Task 91: the wait for the processed room was paused because the app left. RoomPlan can't work out the room in
    /// the background, so that time must not count.
    private var processingWaitIsPaused = false
    private var appObservers: [any NSObjectProtocol] = []
    private var rawData: CapturedRoomData?
    private(set) var hasStarted = false
    var firstStartTime: ContinuousClock.Instant? { coordinator.firstStartTime }
    /// Blind round 3: read back at Start (`RoomPlanStartCheck`), since the receiver was given to the session when the
    /// view was still 0 by 0, and RoomPlan declares that session as possibly missing.
    private weak var sessionWhenMade: RoomCaptureSession?
    private let sessionExistedWhenMade: Bool
    private let appSession: ARSession
    private weak var sessionWhenRun: RoomCaptureSession?
    private var runRequestedAt: TimeInterval?

    init(sessionManager: ARSessionManager) {
        let (events, continuation) = AsyncStream.makeStream(of: RoomCaptureEvent.self)
        coordinator = RoomCaptureCoordinator(continuation: continuation)

        // RoomPlan and annotations must share the same ARSession. Letting RoomCaptureView create
        // its own session here would give the room geometry a different world coordinate frame
        // than the annotations placed afterwards.
        appSession = sessionManager.session
        roomCaptureView = RoomCaptureView(frame: .zero, arSession: sessionManager.session)
        roomCaptureView.delegate = coordinator
        let madeWith: RoomCaptureSession? = roomCaptureView.captureSession
        sessionExistedWhenMade = madeWith != nil
        sessionWhenMade = madeWith
        madeWith?.delegate = coordinator

        eventTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    deinit {
        // A flow can leave the guidance screen without ever starting or cancelling the stream.
        eventTask?.cancel()
        timeoutTask?.cancel()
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
        // Blind round 3: whatever happened since the view was made (its first layout, a new session), the receiver is
        // set on the session that runs now, and what wasn't as assumed is written down.
        let facts = RoomCaptureStartFacts.read(view: roomCaptureView, session: captureSession, receiver: coordinator,
                                               sessionWhenMade: sessionWhenMade, sessionExistedWhenMade: sessionExistedWhenMade,
                                               appSession: appSession)
        // Field, build 107 on iPadOS 27.2.1: RoomPlan's run never reached the app's camera session (no configuration,
        // or only the app's own). The capture session runs the app's camera session, checked, not assumed.
        if RoomPlanStartCheck.mustHandOverTheAppsCameraSession(facts) {
            captureSession.arSession = appSession
            AppLog.record("scan", RoomPlanStartCheck.handOverLine(usesTheAppsCameraSessionAfterwards: captureSession.arSession === appSession))
        }
        captureSession.delegate = coordinator
        roomCaptureView.delegate = coordinator
        sessionWhenRun = captureSession
        runRequestedAt = ProcessInfo.processInfo.systemUptime
        captureSession.run(configuration: RoomCaptureSession.Configuration())
        AppLog.record("scan", RoomPlanStartCheck.line(facts))
        AppLog.scan.info("RoomPlan capture requested")
    }

    // Capture the state before stop() removes the evidence. No image or geometry enters the log.
    func recordStartTimeout() {
        let frame = appSession.currentFrame
        let fresh = frame.map { $0.timestamp > (runRequestedAt ?? .infinity)
            && ProcessInfo.processInfo.systemUptime - $0.timestamp < 1 } ?? false
        let session = captureSession
        let same = session === sessionWhenRun
        let listening = session?.delegate === coordinator
        let visible = roomCaptureView.window != nil && !roomCaptureView.bounds.isEmpty
        AppLog.record("scan", "RoomPlan start timeout freshFrame=\(fresh) roomUpdate=\(coordinator.receivedRoomUpdate) "
                      + "sameSession=\(same && session != nil) receiver=\(listening) visible=\(visible)")
        let configuration = appSession.configuration.map { String(describing: type(of: $0)) }
        AppLog.record("scan", RoomPlanStartCheck.timeoutLine(whoRan: RoomPlanStartCheck.whoRan(configurationType: configuration))
                      + " configuration=\(configuration ?? "none") usesTheAppsCameraSession=\(session?.arSession === appSession)")
    }

    func finishCapture() {
        // pauseARSession is false so the ARSession keeps tracking. The annotation configuration
        // is started on the same session afterwards, which keeps the world origin of the scan (spec §18).
        captureSession?.stop(pauseARSession: false)
        AppLog.record("scan", "RoomPlan stop(pauseARSession: false)")
        AppLog.scan.info("RoomPlan capture stopped, ARSession kept running")
        watchTheApp()
        watchProcessing(.finishTapped)
    }

    /// Task 91: the wait for the processed room counts only while the app is active.
    private func watchTheApp() {
        guard appObservers.isEmpty else { return }
        let center = NotificationCenter.default
        appObservers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.watchProcessing(.appLeft) }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.watchProcessing(.appCameBack) }
            },
        ]
    }

    private func stopWatchingTheApp() {
        for observer in appObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        appObservers = []
    }

    func cancelCapture() {
        coordinator.cancel()
        captureSession?.stop(pauseARSession: true)
        AppLog.record("scan", "RoomPlan stop(pauseARSession: true) for cancel")
        timeoutTask?.cancel()
        stopWatchingTheApp()
        outcome.resolve(.failure(CancellationError()))
        AppLog.scan.info("RoomPlan capture cancelled")
    }

    func result() async throws -> RoomCaptureResult {
        try await outcome.value()
    }

    // MARK: - Events

    private func handle(_ event: RoomCaptureEvent) {
        guard !outcome.isResolved else { return }
        AppLog.record("scan", "RoomPlan event \(String(describing: event).prefix(24)) viewInWindow=\(roomCaptureView.window != nil)")
        switch event {
        case .started:
            hasStarted = true
            if let runRequestedAt {
                AppLog.record("scan", String(format: "RoomPlan said it started %.1f s after the run was asked for",
                                             ProcessInfo.processInfo.systemUptime - runRequestedAt))
            }
            AppLog.scan.info("RoomPlan capture started")
        case .ended(let error):
            if let error {
                // Task b119: the whole error, which the line above cuts short.
                AppLog.record("scan", "RoomPlan error at the end of the capture: \(String(describing: error).prefix(200))")
                // The matching failure arrives through captureView(shouldPresent:error:) as well.
                // It is resolved here too, in case the view callback does not come.
                resolve(.failure(Self.scanError(from: error)))
            } else {
                AppLog.scan.info("RoomPlan capture ended, waiting for the processed room")
                watchProcessing(.captureEnded)
            }
        case .rawDataReady(let data):
            rawData = data
            watchProcessing(.rawDataReady)
        case .processed(let room):
            resolve(.success(.roomPlan(room: room, rawData: rawData)))
        case .failed(let error):
            AppLog.record("scan", "RoomPlan error: \(String(describing: error).prefix(200))")
            resolve(.failure(Self.scanError(from: error)))
        }
    }

    private func resolve(_ newOutcome: Result<RoomCaptureResult, any Error>) {
        timeoutTask?.cancel()
        stopWatchingTheApp()
        if case .failure(let error) = newOutcome, !outcome.isResolved {
            AppLog.scan.error("RoomPlan capture failed: \(String(describing: error), privacy: .public)")
        }
        outcome.resolve(newOutcome)
    }

    /// RoomProcessingWatchdog decides: Finish starts the wait, each sign of life from RoomPlan starts a fresh one.
    /// Task 91: the app leaving pauses the wait, coming back starts a fresh one.
    private func watchProcessing(_ event: RoomProcessingWatchdog.Event) {
        let action = RoomProcessingWatchdog.action(
            for: event, isWatching: timeoutTask != nil, isPaused: processingWaitIsPaused, isResolved: outcome.isResolved
        )
        switch action {
        case .keep:
            return
        case .pause:
            timeoutTask?.cancel()
            timeoutTask = nil
            processingWaitIsPaused = true
            AppLog.record("scan", "processing wait paused, the app is not active")
            return
        case .start:
            AppLog.record("scan", "processing wait started by \(event)")
        case .restart:
            timeoutTask?.cancel()
            AppLog.record("scan", "processing wait started again by \(event)")
        }
        processingWaitIsPaused = false
        // Review finding 9: also when RoomPlan ended the capture by itself, without Finish.
        watchTheApp()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.processingTimeout)
            guard !Task.isCancelled else { return }
            self?.resolve(.failure(ScanError.roomProcessingFailed(reason: "the room scanner did not return a result")))
        }
    }

    // MARK: - Error mapping

    /// Turns RoomPlan's errors into the app's scan errors. The words for the user are in the
    /// package (`ScanFailureCause`). Here every error of RoomPlan is only given its cause.
    static func scanError(from error: any Error) -> ScanError {
        if let scanError = error as? ScanError {
            return scanError
        }
        let cause: ScanFailureCause
        if let captureError = error as? RoomCaptureSession.CaptureError {
            cause = Self.cause(of: captureError)
        } else if let buildError = error as? RoomBuilder.BuildError {
            cause = Self.cause(of: buildError)
        } else {
            cause = .other(error.localizedDescription)
        }
        // Audit PRES-13: the screen says it in the app's words; Apple's own text goes to the flight recorder.
        if let text = cause.recorderText {
            AppLog.record("scan", "room scanner error the app has no words for: \(text)")
        }
        return cause.scanError
    }

    static func cause(of error: RoomCaptureSession.CaptureError) -> ScanFailureCause {
        switch error {
        case .worldTrackingFailure: return .trackingFailed
        case .deviceNotSupported: return .deviceNotSupported
        case .exceedSceneSizeLimit: return .areaTooLarge
        case .deviceTooHot: return .deviceTooHot
        case .invalidARConfiguration: return .internalError
        case .internalError: return .internalError
        @unknown default: return .other(error.localizedDescription)
        }
    }

    static func cause(of error: RoomBuilder.BuildError) -> ScanFailureCause {
        switch error {
        case .insufficientInput: return .notEnoughScanned
        case .exceedSceneSizeLimit: return .areaTooLarge
        case .deviceNotSupported: return .deviceNotSupported
        case .invalidInput: return .internalError
        case .internalError: return .internalError
        @unknown default: return .other(error.localizedDescription)
        }
    }
}

/// Reads back, at Start, what the app assumed about RoomPlan when it made the view.
@MainActor
enum RoomCaptureStartFacts {
    static func read(view: RoomCaptureView, session: RoomCaptureSession, receiver: AnyObject,
                     sessionWhenMade: RoomCaptureSession?, sessionExistedWhenMade: Bool, appSession: ARSession) -> RoomPlanStartCheck.Facts {
        RoomPlanStartCheck.Facts(
            sessionExistedWhenMade: sessionExistedWhenMade,
            receiverWasSet: session.delegate === receiver,
            sameSessionAsWhenMade: sessionWhenMade === session,
            usesTheAppsCameraSession: session.arSession === appSession,
            viewIsInWindow: view.window != nil,
            viewWidth: Double(view.bounds.width),
            viewHeight: Double(view.bounds.height),
            appIsActive: UIApplication.shared.applicationState == .active
        )
    }
}
