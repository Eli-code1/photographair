import Foundation
import IndoorAirMapperCore
import Observation
import UIKit

/// The steps of one room scan: guidance, capture, processing, and the result.
/// `ScanFlowView` draws the current phase and forwards the buttons. All decisions are made here
/// or in the package (`ScanRules`, `ScanAlignmentCheck`).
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
        /// The user left the flow. It is over.
        case cancelled
    }

    struct ScanCompletion: Equatable {
        /// Shown on the completion screen. The scan is saved, but the user should know about these.
        var warnings: [String]
        /// Result of the check that the room model lines up with the camera view, as it was
        /// saved. Nil when it could not be saved.
        var alignment: ScanAlignmentDocument?
        /// Why nothing may be placed yet, nil when placing is allowed.
        var placementBlockMessage: String?
        /// Set when "Continue Anyway" or "Continue" could not be recorded.
        var choiceError: String?
        /// True when the coordinate frame of the scan could not be verified. The camera stays
        /// on, and "Try Again" makes another attempt.
        var frameIsLost = false
        /// False when the position could not be confirmed in several attempts.
        var offersTryAgain = true
        /// After "Scan as New Room": set when the scan differs clearly from the room it was
        /// started from. "This scan looks different from Porch. Is it the same room?"
        var otherRoomQuestion: String?
        /// Why the name that was typed for the room could not be used or saved.
        var renameError: String?
        /// Task 91: the vents tapped in the scan this one replaced were renewed with it.
        var ventsRenewedLine: String?

        var verdict: ScanAlignmentVerdict? {
            alignment?.result.verdict
        }
    }

    static let rescanBlockedMessage = ScanRules.rescanBlockedMessage

    /// Spec §134: the room is kept even though the model file is missing.
    static let modelFileWarning = ScanRules.modelFileWarning

    /// RoomPlan returns an empty room without an error when it saw too little, for example when
    /// the iPad was not moved. The user must not be left thinking the walls were captured.
    static let emptyScanWarning = ScanRules.emptyScanWarning

    /// How long the capture waits for its view to be on screen before reporting a failure.
    static let captureViewTimeout: Duration = .seconds(3)

    let projectID: UUID
    /// The room being scanned. Changes when the user chooses "Scan as New Room".
    private(set) var roomID: UUID
    /// Task 139: the room the flow was opened for.
    let openedRoomID: UUID
    let searchesForHVAC: Bool
    /// Task 53: the scan saves ARKit's map of the room (`FeatureFlags.worldMapPersistence`).
    let savesWorldMap: Bool
    /// Task 59: the Diagnostics switch "Save scan pictures for the dataset", read when the flow opens.
    let savesDatasetFrames: Bool

    private(set) var phase: Phase {
        didSet { AppLog.record("scan", "phase \(String(describing: phase).prefix(24)) \(sessionManager.sessionDescription)") }
    }
    /// True when the room already has a scan that the new one will replace.
    private(set) var replacesExistingScan = false
    /// When the running capture started.
    private(set) var captureStartedAt: Date?
    /// Details of the last save, for diagnostics.
    private(set) var lastSummary: ScanSaveSummary?
    /// How many samples for the alignment check were taken during the running or last capture.
    private(set) var samplesDuringCapture: [ScanAlignmentSample] = []

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let sessionManager: ARSessionManager
    @ObservationIgnored private let gate: ScanAlignmentGate
    @ObservationIgnored private let roomSession: RoomSessionController
    @ObservationIgnored private let hvacPipeline: HVACDetectionPipeline
    @ObservationIgnored private let makeCaptureService: () -> (any RoomCapturing)?
    /// One capture service per capture. A finished or cancelled one cannot be started again.
    @ObservationIgnored private var captureService: (any RoomCapturing)?
    @ObservationIgnored private var resultTask: Task<Void, Never>?
    /// Removes the previous scan once the capture runs, then takes samples until it ends.
    @ObservationIgnored private var captureTask: Task<Bool, Never>?
    @ObservationIgnored private var locationAttemptID: UUID?
    @ObservationIgnored private var collector = ScanAlignmentSampleCollector()
    @ObservationIgnored private var positionCheckTask: Task<Void, Never>?
    /// Task 83: the completion screen of this scan already started a check by itself.
    @ObservationIgnored private var positionCheckStartedByItself = false
    /// The room that "Scan as New Room" was started from, nil for an ordinary scan.
    @ObservationIgnored private var rescanOrigin: (roomID: UUID, name: String)?
    /// Task 64: true while the room was made by "Scan as New Room" of this flow and has no saved
    /// scan yet. Such a room is removed again when its scan ends before any room data.
    @ObservationIgnored private var roomWasCreatedForThisScan = false
    /// Task 64: the running or last capture had room data (`ScanRules.captureHasRoomData`).
    /// From that moment the previous scan of the room is gone.
    @ObservationIgnored private(set) var captureHadRoomData = false
    /// Task 91: the frame of the session when the place was first held during the capture, and whether it changed
    /// or was lost afterwards (`watchFrameDuringCapture`).
    @ObservationIgnored private var captureFrameStamp: FrameStamp?
    @ObservationIgnored private var captureFrameWasDisturbed = false
    /// Task 64: what the end of a scan that saved nothing did with the room, for the self test.
    @ObservationIgnored private(set) var lastUnsavedScanOutcome: ScanRules.UnsavedScanRoom?
    /// Task b119, task 91: the room's scan from before this capture, set aside on disk with the vents tapped in it when
    /// the capture had room data. A capture that saves nothing puts it back (`PreviousScanHold`), and so does the next
    /// launch when the app ends meanwhile.
    @ObservationIgnored private var setAside: SetAsideScan?
    /// Task 91 (audit C2): how many vents tapped in the scan being replaced the new scan renews, for the guidance.
    private(set) var ventsToRenew = 0
    /// Audit SCAN-7: true while "Scan as New Room" makes the room.
    @ObservationIgnored private var isMakingTheNewRoom = false
    /// Audit SCAN-10: the start of the capture on the iPad's uptime, which no change of the clock moves.
    @ObservationIgnored private var captureClock: ScanCaptureClock?
    /// Task 91: the line of the scan-finished screen when the new scan renewed vents of the scan before.
    private(set) var ventsRenewedLine: String?
    /// Task b119, review finding 1: the hold and removal of the earlier scan while it runs.
    @ObservationIgnored private var removal: Task<Bool, Never>?
    /// Task b119: true once a capture that saved nothing gave the room its earlier scan back.
    private(set) var earlierScanWasKept = false
    /// What the samples of the running capture cover so far.
    private(set) var captureCoverage = ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0)
    /// For how long the iPad has had trouble knowing its place during the running capture.
    @ObservationIgnored private var captureWatch = PositionSensingWatch()
    /// What the recording was told about the warnings of the running capture.
    @ObservationIgnored private var captureRecord = ScanCaptureRecord()
    /// Task 47: asks once to look up at the ceiling while vents are searched.
    @ObservationIgnored private var lookUpReminder = ScanLookUpReminder(searchesForVents: false)
    /// Task 83: what the capture hint shows, steadied so nothing flashes.
    @ObservationIgnored private var hintSteadiness = HintSteadiness()
    /// Task 53: says once to move a little more while the map of the room is still weak.
    @ObservationIgnored private var findAgainHint = WorldMapCaptureHint()
    @ObservationIgnored private var hasRecordedEndOfCapture = false
    /// True after "Scan Again": this flow made a scan that the user did not accept, and the
    /// session still holds its frame. See `ScanRules.releasesSessionWhenLeaving`.
    @ObservationIgnored private var producedScanThatWasNotAccepted = false
    /// How the samples after the switch were found, for diagnostics.
    private(set) var lastSamplesAfterSwitch: DepthSampleBatch?
    /// Task 118: the samples the check of the scan judged, for the measurement of the scan's frame right after it.
    @ObservationIgnored private var samplesOfTheScansCheck: [ScanAlignmentSample] = []

    #if DEBUG
    /// For the device self test only: the next scan is treated as if the coordinate frame had
    /// not been held when it ended, to exercise the path of the delayed check.
    @ObservationIgnored var debugTreatsFrameAsNotHeld = false
    /// For the device self test only: the verdict the next scan gets, whatever was measured.
    @ObservationIgnored var debugForcedVerdict: ScanAlignmentVerdict?
    /// For the device self test only (`ownPicture`): the capture is kept alive after the scan,
    /// as the app did before 9004df1. A camera view made then draws a black picture.
    @ObservationIgnored var debugKeepsCaptureAlive = false
    #endif

    /// `makeCaptureService` returns nil on a device that cannot scan. The flow then shows only
    /// the unsupported device message (spec §8: no silent fake LiDAR mode).
    init(
        projectID: UUID,
        roomID: UUID,
        store: any ProjectStoring,
        sessionManager: ARSessionManager,
        sampler: any ScanSampling,
        hvacPipeline: HVACDetectionPipeline,
        searchesForHVAC: Bool,
        savesWorldMap: Bool = true,
        savesDatasetFrames: Bool = false,
        makeCaptureService: @escaping () -> (any RoomCapturing)?
    ) {
        self.projectID = projectID
        self.roomID = roomID
        openedRoomID = roomID
        self.store = store
        self.sessionManager = sessionManager
        let gate = ScanAlignmentGate(store: store, sessionManager: sessionManager, sampler: sampler)
        self.gate = gate
        roomSession = RoomSessionController(store: store, sessionManager: sessionManager, hvacPipeline: hvacPipeline, gate: gate)
        self.hvacPipeline = hvacPipeline
        self.searchesForHVAC = searchesForHVAC
        self.savesWorldMap = savesWorldMap
        self.savesDatasetFrames = savesDatasetFrames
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
            sampler: DepthSampler(sessionManager: sessionManager),
            hvacPipeline: environment.hvacPipeline,
            searchesForHVAC: environment.featureFlags.automaticHVACDetection,
            savesWorldMap: environment.featureFlags.worldMapPersistence,
            savesDatasetFrames: environment.featureFlags.datasetFrameCapture,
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
        // Audit APP-5: the stand-in capture is for the simulator's tests; a TestFlight build never reads the argument.
        #if DEBUG
        if launchArguments.contains(MockRoomCaptureService.launchArgument) {
            #if targetEnvironment(simulator)
            if launchArguments.contains("-uiTestingTemporaryDiskStore"),
               let flag = launchArguments.first(where: { $0.hasPrefix("-scanReplay=") }),
               let scenario = ScanReplay(rawValue: String(flag.dropFirst("-scanReplay=".count))) {
                return MockRoomCaptureService(replay: scenario)
            }
            #endif
            return MockRoomCaptureService()
        }
        #endif
        return nil
    }

    /// The live capture view, while there is one to show.
    var captureView: UIView? {
        switch phase {
        case .starting, .capturing, .processing:
            return captureService?.captureView
        case .preparing, .rescanBlocked, .guidance, .complete, .failed, .cancelled:
            return nil
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private(set) var replayRequestsCancel = false
    #endif

    /// True once RoomPlan has reported that the capture is really running.
    var captureHasStarted: Bool {
        captureService?.hasStarted ?? false
    }

    // MARK: - Before the capture

    /// Decides whether this room may be scanned. Safe to call more than once.
    func prepare() async {
        // Task b119, review finding 2: a scan that comes back from a capture that saved nothing is put back first.
        // Task 91: and every scan the last launch left set aside.
        await PendingScanRestore.waitForLaunch()
        await PendingScanRestore.wait(for: roomID)
        guard phase == .preparing else { return }
        do {
            let annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
            let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
            // A file that can't be read may hold a placed sensor, so it stops the scan as annotations do.
            let sessions = try await co2Sessions()
            guard phase == .preparing else { return }
            replacesExistingScan = room.scanStatus == .complete
            // Task 91 (audit C2): the vents tapped during the scan being replaced are renewed with it; anything else
            // placed still sends the room to Scan as New Room.
            let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: room.scanCompletedAt)
            ventsToRenew = renewal.vents.count
            phase = ScanRules.canRescanInPlace(annotations: renewal.remaining, co2Sessions: sessions) ? .guidance : .rescanBlocked
        } catch {
            fail(with: error)
        }
    }

    /// Build 78: the CO2 readings of the room: a sensor's place is in the frame of the scan too.
    private func co2Sessions() async throws -> [CO2Session] {
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) else { return [] }
        return try CO2SessionsFile.load(from: directory)
    }

    /// Build 78: the line of the completion screen while the map of the scan is weak. Looking
    /// around saves a better one by itself (`RoomSessionController.watchWorldMapImprovement`), and
    /// the line goes then. Read once a second: nothing here is observable.
    var weakMapLine: String? {
        WorldMapCaptureHint.completionLine(kept: sessionManager.keptWorldMap?.mappingStatus, frameIsHeld: sessionManager.worldFrameState == .held)
    }

    /// Task 139 (store recheck, pass 14): the room the room screen shows once the flow closes. After "Scan as New Room"
    /// it is the new room, unless that room was removed again because its scan captured nothing (`ScanFlowLanding`).
    var landingRoomID: UUID {
        ScanFlowLanding.roomToShow(openedFor: openedRoomID, scanned: roomID, unsavedScanOutcome: lastUnsavedScanOutcome)
    }

    /// Creates "<name> (rescan)" in the same project and scans that room instead.
    /// The annotated room and its annotations stay exactly as they are.
    func scanAsNewRoom() async {
        // Audit SCAN-7: a second tap while the first makes the room does nothing (it would make a second, empty room).
        guard phase == .rescanBlocked, !isMakingTheNewRoom else { return }
        isMakingTheNewRoom = true
        defer { isMakingTheNewRoom = false }
        do {
            let original = try await store.loadRoom(projectID: projectID, roomID: roomID)
            let existing = try await store.roomSummaries(projectID: projectID).map(\.room.name)
            let name = ScanRules.rescanRoomName(for: original.name, existingNames: existing)
            let room = try await store.createRoom(projectID: projectID, name: name)
            guard phase == .rescanBlocked else { return }
            rescanOrigin = (original.id, original.name)
            roomID = room.id
            roomWasCreatedForThisScan = true
            replacesExistingScan = false
            phase = .guidance
            AppLog.scan.info("Created a new room for the rescan of an annotated room")
        } catch {
            fail(with: error)
        }
    }

    func start() async {
        await prepare()
        guard phase == .guidance, let captureService else { return }
        // Set before the first wait, so a second tap on Start finds nothing to start.
        phase = .starting
        guard await CameraPermission.ensureGranted() else {
            // The user may have left the flow while the permission question was on screen.
            // Then there is nobody to show a failure to, and `cancel()` has done what was needed.
            if phase == .starting {
                fail(with: ScanError.cameraPermissionDenied)
            }
            return
        }
        guard phase == .starting else { return }
        // Task 91 (audit C2): asked again at Start, since vents can be saved after the check of `prepare`.
        guard await mayStillScanInPlace() else { return }
        // Resolve the permission prompt before turning on the camera. Observing the fix never delays capture.
        await RoomLocationRecorder.shared.requestPermissionIfNeeded()
        guard phase == .starting else { return }
        // RoomPlan is started only once its view is in the window at its real size.
        // The view shows the capture view as soon as the phase is `starting`.
        let mounted = await waitUntilOnScreen(captureService.captureView)
        guard phase == .starting else { return }
        guard !Task.isCancelled else {
            cancel()
            return
        }
        guard mounted || captureService is MockRoomCaptureService else {
            AppLog.record("scan", "RoomPlan was not requested because the camera view never appeared")
            fail(with: ScanError.roomProcessingFailed(reason: "the camera view did not appear"))
            return
        }

        // This replaces a placement lock of the previous scan with the lock of a running
        // capture ("Placing opens when the scan is finished and checked."): from here on the session
        // belongs to the new scan, and nothing can be placed during a capture anyway.
        if let held = sessionManager.activeRoomID, held != roomID {
            // A scan takes the session over. What ran for the room before it ends here.
            roomSession.handle(.scanOfAnotherRoomBegan, roomID: held)
        }
        sessionManager.beginRoom(roomID)
        // Releasing the capture view would stop the shared session (see `holdCapture`).
        sessionManager.holdCapture(captureService)
        // From here on the session belongs to the new capture, not to the scan before it.
        producedScanThatWasNotAccepted = false
        locationAttemptID = RoomLocationRecorder.shared.beginScan()
        let requestedAt = ContinuousClock.now
        captureService.startCapture()
        collector = ScanAlignmentSampleCollector()
        captureCoverage = ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0)
        captureWatch.reset()
        captureRecord = ScanCaptureRecord()
        lookUpReminder = ScanLookUpReminder(searchesForVents: searchesForHVAC)
        hintSteadiness = HintSteadiness()
        findAgainHint = WorldMapCaptureHint()
        hasRecordedEndOfCapture = false
        samplesDuringCapture = []
        captureHadRoomData = false
        captureFrameStamp = nil
        captureFrameWasDisturbed = false
        lastUnsavedScanOutcome = nil
        setAside = nil
        ventsRenewedLine = nil
        earlierScanWasKept = false
        captureStartedAt = Date()
        captureClock = ScanCaptureClock(startedAtUptime: ProcessInfo.processInfo.systemUptime)
        phase = .capturing

        captureTask = Task { [weak self] in
            await self?.runCapture(of: captureService, requestedAt: requestedAt) ?? false
        }
        resultTask = Self.deliverResult(of: captureService, save: { [weak self] result in
            await self?.save(result)
        }, fail: { [weak self] error in
            self?.fail(with: error)
        })
    }

    /// Waits for the capture's result and hands it to `save`, or a failure to `fail`. A cancel by the user is neither:
    /// `cancel()` already put everything back.
    ///
    /// Blind round 3 (R3-1): the task holds the capture only while it waits. Until 2026-12-15 it held it until `save`
    /// returned, so `save` setting `captureService = nil` and the session manager letting its copy go freed nothing:
    /// RoomPlan's view lived through the wait and the annotation configuration that were meant to follow its release
    /// (6cf7973f), and went only under the Room Scanned screen (`ScanResultDeliveryTests`).
    static func deliverResult(
        of service: any RoomCapturing,
        save: @escaping @MainActor (RoomCaptureResult) async -> Void,
        fail: @escaping @MainActor (any Error) -> Void
    ) -> Task<Void, Never> {
        Task { [weak service] in
            do {
                let result = try await waitForResult(of: service)
                await save(result)
            } catch is CancellationError {
            } catch {
                fail(error)
            }
        }
    }

    /// The capture is held here, for the wait only. One that is already gone can't deliver anything.
    private static func waitForResult(of service: (any RoomCapturing)?) async throws -> RoomCaptureResult {
        guard let service else {
            // Nothing lets the capture go while it runs, so this would be a new fault: said, not hidden.
            AppLog.record("scan", "the capture was gone before its result was waited for")
            throw ScanError.roomProcessingFailed(reason: "the room scanner went away before it finished")
        }
        return try await service.result()
    }

    /// Task 91 (audit C2): at Start, the room may still be scanned in place: only vents tapped in the scan being
    /// replaced are placed. Otherwise the flow offers Scan as New Room. A room this flow made has nothing to check.
    private func mayStillScanInPlace() async -> Bool {
        guard !roomWasCreatedForThisScan else { return true }
        do {
            let annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
            let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
            let sessions = try await co2Sessions()
            guard phase == .starting else { return false }
            let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: room.scanCompletedAt)
            ventsToRenew = renewal.vents.count
            guard ScanRules.canRescanInPlace(annotations: renewal.remaining, co2Sessions: sessions) else {
                AppLog.record("scan", "the room has things placed in its scan, so it is scanned as a new room")
                phase = .rescanBlocked
                return false
            }
            return true
        } catch {
            fail(with: error)
            return false
        }
    }

    private func waitUntilOnScreen(_ view: UIView) async -> Bool {
        let deadline = ContinuousClock.now + Self.captureViewTimeout
        while phase == .starting, !Task.isCancelled {
            if view.window != nil, view.bounds.width > 0, view.bounds.height > 0 {
                return true
            }
            guard ContinuousClock.now < deadline else { return false }
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return false }
        }
        return false
    }

    // MARK: - During the capture

    /// Returns true when the capture really started. The previous scan of the room is removed
    /// only once the capture has room data (task 64): a capture that fails before, for example
    /// one that never leaves "relocalizing", leaves the room as it was. `save` removes it for a
    /// capture that delivered a result without that moment.
    private func runCapture(of service: any RoomCapturing, requestedAt start: ContinuousClock.Instant) async -> Bool {
        let requestTime = ProcessInfo.processInfo.systemUptime
        var startup = ScanStartup()
        while startup.decision == .waiting {
            var fresh = (sessionManager.currentFrameWhileRunning?.timestamp ?? 0) > requestTime
            #if DEBUG && targetEnvironment(simulator)
            if let mock = service as? MockRoomCaptureService, let sample = mock.replaySample {
                fresh = sample.fresh
                if sample.cancelled, phase == .capturing { replayRequestsCancel = true }
            }
            #endif
            let elapsed = start.duration(to: .now)
            let acknowledgedAfter: Duration?
            if let real = service as? RoomCaptureService {
                acknowledgedAfter = real.firstStartTime.map { start.duration(to: $0) }
            } else {
                acknowledgedAfter = service.hasStarted ? elapsed : nil
            }
            startup.poll(elapsed: elapsed, acknowledgedAfter: acknowledgedAfter, freshFrame: fresh,
                         cancelled: Task.isCancelled || (phase != .capturing && phase != .processing))
            if startup.decision == .waiting { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard startup.decision != .cancelled else { return false }
        guard startup.decision == .started else {
            AppLog.record("scan", "Capture startup failed \(startup.decision.rawValue)")
            (service as? RoomCaptureService)?.recordStartTimeout()
            service.cancelCapture()
            fail(with: ScanError.roomProcessingFailed(reason: "the room scanner did not start"))
            return false
        }
        let isSimulated = service is MockRoomCaptureService
        // Blind round 3: RoomPlan saying it started is not the camera giving pictures; the recorder says which.
        let startedAt = ProcessInfo.processInfo.systemUptime
        var firstFrame = RoomPlanFirstFrameWatch(startedAt: startedAt)
        var trackingHasBeenNormal = false
        var datasetFrames: DatasetFrameRecorder?
        defer { datasetFrames?.recordSummary() }
        // Walls that are seen during the walk must be part of the alignment check, not only
        // what the camera looks at when the scan ends.
        while phase == .capturing, !Task.isCancelled {
            if !captureHadRoomData {
                trackingHasBeenNormal = trackingHasBeenNormal || sessionManager.trackingCondition == .normal
                if ScanRules.captureHasRoomData(trackingHasBeenNormal: trackingHasBeenNormal, captureIsSimulated: isSimulated) {
                    guard await removePreviousScan(cancelling: service) else { return false }
                    guard phase == .capturing else { return true }
                    // Only now: the pipeline writes hvac-candidates.json, and `beginNewScan` has just
                    // deleted the file of the previous scan. Started earlier, its first candidates could
                    // be deleted with it.
                    if searchesForHVAC {
                        hvacPipeline.start(projectID: projectID, roomID: roomID)
                    }
                    // Task 59: camera pictures for the owner's dataset, only with the Diagnostics switch on.
                    if savesDatasetFrames, let roomDirectory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID) {
                        datasetFrames = DatasetFrameRecorder(sessionManager: sessionManager, roomID: roomID, roomDirectory: roomDirectory, scanStartedAt: Date())
                    }
                    guard phase == .capturing else { return true }
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            if !isSimulated, let line = firstFrame.observe(
                hasFreshFrame: (sessionManager.currentFrameWhileRunning?.timestamp ?? 0) > startedAt, at: now
            ) {
                AppLog.record("scan", line)
            }
            if collector.isDue(at: now) {
                watchFrameDuringCapture()
                collector.add(gate.liveSamples().samples, at: now)
                samplesDuringCapture = collector.samples
                let coverage = ScanCoverage.of(collector.samples)
                if coverage != captureCoverage {
                    captureCoverage = coverage
                }
            }
            datasetFrames?.tick()
            watchPitchDuringCapture()
            watchMappingDuringCapture()
            watchTrackingDuringCapture(at: now)
            try? await Task.sleep(for: .milliseconds(250))
        }
        return true
    }

    /// The moment the capture has room data: the files of the previous scan go, and the room
    /// says "not scanned" until the new scan is saved. Returns false when that failed.
    private func removePreviousScan(cancelling service: (any RoomCapturing)?) async -> Bool {
        captureHadRoomData = true
        // Task b119, review finding 1: a restore asked for meanwhile waits for this to end.
        let task = Task { @MainActor in await self.holdAndRemovePreviousScan(cancelling: service) }
        removal = task
        return await task.value
    }

    /// Task b119, task 91: the earlier scan is set aside first, on disk, with the vents tapped in it, then the rest of
    /// it goes. A room that can't be read, or whose scan can't be set aside, keeps its scan: the capture fails. A flow
    /// that ended while the scan was set aside puts it back (`restoreHeldScan` waits for this).
    private func holdAndRemovePreviousScan(cancelling service: (any RoomCapturing)?) async -> Bool {
        if setAside == nil {
            do {
                setAside = try await PreviousScanHold.setAside(store: store, projectID: projectID, roomID: roomID, at: Date())
            } catch {
                AppLog.record("scan", "the earlier scan could not be set aside, so nothing was removed: \(String(describing: error).prefix(200))")
                if phase == .capturing || phase == .processing {
                    service?.cancelCapture()
                    fail(with: error)
                }
                return false
            }
            if let setAside { AppLog.record("scan", "earlier scan set aside vents=\(setAside.vents.count)") }
            guard phase == .capturing || phase == .processing else {
                AppLog.record("scan", "the scan ended while the earlier scan was set aside; it is put back")
                return false
            }
        }
        AppLog.record("scan", "capture has room data, the previous scan of the room is removed\(setAside == nil ? "" : " and set aside until the new one is saved")")
        do {
            try await ScanResultSaver(store: store).beginNewScan(projectID: projectID, roomID: roomID, at: Date())
            // Task b107, fix round 1: a vent tapped in the scan before and never saved isn't kept in this one.
            if let captureStartedAt {
                await HVACScanMarkStore.dropMarks(madeBefore: captureStartedAt, store: store, projectID: projectID, roomID: roomID)
            }
            return true
        } catch {
            AppLog.scan.error("The previous scan could not be removed: \(String(describing: error), privacy: .public)")
            if phase == .capturing || phase == .processing {
                service?.cancelCapture()
                fail(with: error)
            }
            return false
        }
    }

    /// Task 47: the pitch of the camera, from the newest frame the session manager already
    /// hands out (the same read as the tracking state), for the reminder to look up.
    private func watchPitchDuringCapture() {
        guard captureStartedAt != nil else { return }
        let pitch = sessionManager.currentFrameWhileRunning.flatMap { ScanLookUpReminder.pitchDegrees(cameraToWorld: $0.camera.transform) }
        lookUpReminder.observe(pitchDegrees: pitch, elapsedSeconds: captureElapsedSeconds,
                               wallsCovered: captureCoverage.hasEnoughWalls && captureCoverage.hasEnoughDirections)
    }

    /// Task 53: the mapping status of the newest reading, for the hint about the map.
    private func watchMappingDuringCapture() {
        guard savesWorldMap, captureStartedAt != nil, let status = sessionManager.recentWorldMapping.last else { return }
        let wasShown = findAgainHint.shownSinceSeconds != nil
        findAgainHint.observe(status: status, elapsedSeconds: captureElapsedSeconds)
        if !wasShown, findAgainHint.shownSinceSeconds != nil {
            AppLog.record("scan", "capture hint for the map of the room: status=\(status.rawValue)")
        }
    }

    private func watchTrackingDuringCapture(at now: TimeInterval) {
        let tracking = sessionManager.trackingCondition
        _ = captureWatch.observe(tracking, at: now)
        // What the user is told goes into the recording: the first state of every capture,
        // also when it is "none", and every change after it.
        if let line = captureRecord.line(warning: captureWarning(at: Date()), tracking: tracking, coverage: captureCoverage) {
            AppLog.record("scan", line)
        }
    }

    /// Once per capture, while the phase is still `capturing`.
    private func recordEndOfCapture() {
        guard !hasRecordedEndOfCapture, captureStartedAt != nil else { return }
        hasRecordedEndOfCapture = true
        let now = Date()
        // A capture that ended before the first look at it still has its first state in the recording.
        watchTrackingDuringCapture(at: ProcessInfo.processInfo.systemUptime)
        AppLog.record("scan", ScanCaptureRecord.endLine(
            after: captureElapsedSeconds, coverage: captureCoverage, problems: captureProblems(at: now, whenFinishing: true)
        ))
    }

    /// What a tap on "Finish Room" asks first. Nil when it finishes right away.
    func finishQuestion(at date: Date) -> ScanFinishQuestion? {
        guard phase == .capturing, captureStartedAt != nil else { return nil }
        // Task 109: Finish Room works from the first second, so the question also counts what was not seen in the
        // first seconds, before the hints start.
        return ScanCaptureAdvice.finishQuestion(
            for: captureProblems(at: date, whenFinishing: true),
            troubleSeconds: captureWatch.secondsNotNormal(at: ProcessInfo.processInfo.systemUptime)
        )
    }

    /// The question is on screen.
    func recordFinishQuestion() {
        AppLog.record("scan", ScanCaptureRecord.questionLine(for: captureProblems(at: Date(), whenFinishing: true), coverage: captureCoverage))
    }

    /// "Keep Scanning" or "Finish Anyway".
    func answerFinishQuestion(finishesAnyway: Bool) {
        AppLog.record("scan", ScanCaptureRecord.answerLine(finishesAnyway: finishesAnyway))
        if finishesAnyway {
            finish()
        }
    }

    /// Audit SCAN-10: how long the capture has run, on the uptime clock. 0 before it started.
    private var captureElapsedSeconds: TimeInterval {
        captureClock?.elapsedSeconds(atUptime: ProcessInfo.processInfo.systemUptime) ?? 0
    }

    /// What is known about the running capture right now (`ScanCaptureAdvice`). `whenFinishing` is for a tap on
    /// "Finish Room" and the end of the capture: what was not seen counts from the first second then.
    func captureProblems(at date: Date, whenFinishing: Bool = false) -> [ScanCaptureProblem] {
        guard phase == .capturing, captureStartedAt != nil else { return [] }
        let notNormalFor = captureWatch.secondsNotNormal(at: ProcessInfo.processInfo.systemUptime)
        return ScanCaptureAdvice.problems(
            tracking: sessionManager.trackingCondition,
            secondsTrackingNotNormal: notNormalFor,
            coverage: captureCoverage,
            elapsedSeconds: captureElapsedSeconds,
            whenFinishing: whenFinishing
        )
    }

    /// What to tell the user during the capture, with what to do. Nil for nothing. Task 47: the
    /// reminder to look up at the ceiling when nothing else is to be said.
    func captureWarning(at date: Date) -> String? {
        let elapsed = captureElapsedSeconds
        let shown = phase == .capturing && lookUpReminder.isShown(elapsedSeconds: elapsed)
        let mapHint = phase == .capturing && findAgainHint.isShown(elapsedSeconds: elapsed)
        let raw = ScanCaptureAdvice.captureHint(for: captureProblems(at: date), lookUpReminderIsShown: shown, findAgainHintIsShown: mapHint)
        // Task 83: shown only once it holds, and then long enough to read.
        return hintSteadiness.shown(for: raw, at: elapsed)
    }

    /// True when what the capture screen says now must be acted on now (`AppMessage`).
    func captureWarningIsUrgent(at date: Date) -> Bool {
        ScanCaptureAdvice.notice(for: captureProblems(at: date))?.kind == .mustAct
    }

    /// True while the capture runs, except for a short while when the iPad has lost its place
    /// (`ScanCaptureAdvice.longestFinishLockSeconds`). Task 109: no minimum time.
    func isFinishAllowed(at date: Date) -> Bool {
        guard phase == .capturing, captureHasStarted, captureStartedAt != nil else { return false }
        return ScanCaptureAdvice.isFinishAllowed(
            with: captureProblems(at: date),
            troubleSeconds: captureWatch.secondsNotNormal(at: ProcessInfo.processInfo.systemUptime)
        )
    }

    /// What "Finish Room" still needs: what has not been seen yet ("Still missing: the floor.").
    func finishHint(at date: Date) -> String? {
        guard phase == .capturing, captureStartedAt != nil else { return nil }
        return ScanCaptureAdvice.finishHint(
            for: captureProblems(at: date),
            troubleSeconds: captureWatch.secondsNotNormal(at: ProcessInfo.processInfo.systemUptime)
        )
    }

    /// `ignoringTheLock` exists for the device self test, which finishes on its own schedule, also while the iPad
    /// is still finding its place.
    func finish(ignoringTheLock: Bool = false) {
        guard phase == .capturing, captureHasStarted else { return }
        guard ignoringTheLock || isFinishAllowed(at: Date()) else { return }
        // Review 2 of task 100, finding B: the watch after a short inactive moment gets its last look before RoomPlan
        // stops, and before the place of the capture is noted, so what it finds is part of that.
        sessionManager.endInactiveMomentWatch()
        watchFrameDuringCapture()
        recordEndOfCapture()
        phase = .processing
        // Task 91: the vent search rests until the completion screen shows, so nothing of it runs on the Neural
        // Engine while RoomPlan works out the room.
        hvacPipeline.pauseForProcessing()
        // The marker must be in the session before RoomPlan stops, so ARKit carries it along
        // when the configuration changes afterwards.
        sessionManager.markScanFrame()
        captureService?.finishCapture()
    }

    /// Task 91: whether the place was held all through the capture, under one frame. The samples of such a capture
    /// are the evidence of the check after the scan even when the place is lost after Finish.
    private func watchFrameDuringCapture() {
        guard !captureFrameWasDisturbed else { return }
        let held = sessionManager.isFrameVerified(for: roomID)
        if let stamp = captureFrameStamp {
            if !held || sessionManager.frameStamp != stamp {
                captureFrameWasDisturbed = true
                AppLog.record("scan", "the place was not held all through the capture \(sessionManager.sessionDescription)")
            }
        } else if held {
            captureFrameStamp = sessionManager.frameStamp
        }
    }

    private var frameHeldThroughTheCapture: Bool {
        captureFrameStamp != nil && !captureFrameWasDisturbed
    }

    /// Leaves the flow. A capture that has not started yet leaves the room exactly as it was,
    /// and the session too, unless this flow made a scan that was not accepted.
    /// Task 64: a capture that runs leaves the room as it was until it has room data; from then
    /// on the previous scan's files are gone (see `beginNewScan`). Task b119: a copy is held, and the
    /// room gets that scan back (`restoreHeldScan`). A room that "Scan as New Room" made is removed again when nothing of it
    /// was captured (`settleRoomAfterUnsavedScan`). Once "Finish Room" was tapped the files of
    /// the scan are being saved, and the flow cannot be left until that is done.
    func cancel() {
        cancelPositionCheck()
        switch phase {
        case .capturing:
            discardLocationAttempt()
            captureService?.cancelCapture()
            resultTask?.cancel()
            captureTask?.cancel()
            releaseSession()
            phase = .cancelled
            settleRoomAfterUnsavedScan()
        case .starting, .guidance, .rescanBlocked, .preparing:
            // No capture runs. `start()` sees the phase and stops if it was on its way.
            releaseSessionIfThisFlowMustGiveItUp()
            phase = .cancelled
            settleRoomAfterUnsavedScan()
        case .processing, .complete, .failed, .cancelled:
            break
        }
    }

    /// Task 64: after a scan that saved nothing. A room that "Scan as New Room" made for it is
    /// removed again when the capture had no room data (pull d: "Test (rescan)" and
    /// "Test (rescan 2)" were left empty). Every other room stays (`ScanRules.roomAfterUnsavedScan`).
    private func settleRoomAfterUnsavedScan() {
        // A failure after a cancel, or the other way round, finds the room settled already.
        guard lastUnsavedScanOutcome != .removeTheNewRoom else { return }
        let outcome = ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: roomWasCreatedForThisScan, captureHadRoomData: captureHadRoomData)
        lastUnsavedScanOutcome = outcome
        AppLog.record("scan", "room after a scan that saved nothing: \(outcome.rawValue) createdForThisScan=\(roomWasCreatedForThisScan) roomData=\(captureHadRoomData)")
        restoreHeldScan()
        guard outcome == .removeTheNewRoom else { return }
        roomWasCreatedForThisScan = false
        let store = store, projectID = projectID, roomID = roomID
        Task {
            do {
                let readings = await CO2RunningReadings.sessions(ofRoom: roomID, projectID: projectID, store: store)
                try await store.deleteRoom(projectID: projectID, roomID: roomID)
                CO2ReadingReminders.remove(for: readings)
                AppLog.record("scan", "the new room of the scan was removed again room=\(roomID.uuidString)")
            } catch {
                AppLog.record("scan", "the new room of the scan could not be removed: \(String(describing: error).prefix(200))")
            }
        }
    }

    /// Task b119: a capture that saved nothing gives the room its earlier scan back. It waits for the
    /// removal of that scan's files (review finding 1), then the vent search of this capture is dropped
    /// and the marks written, so nothing of it lands on the files that come back. A new scan of the
    /// room waits for this (`PendingScanRestore`, review finding 2). The model stays alive until it is done.
    private func restoreHeldScan() {
        let removal = removal
        let previous = PendingScanRestore.task(for: roomID)
        let store = store, projectID = projectID, roomID = roomID, pipeline = hvacPipeline
        let task = Task { @MainActor in
            await previous?.value
            _ = await removal?.value
            // Task 91: what is set aside on disk is the truth, also when this flow ended while it was being set aside.
            guard await store.setAsideScanRecord(projectID: projectID, roomID: roomID) != nil else { return }
            self.setAside = nil
            await pipeline.dropScan(of: roomID)
            await HVACScanMarkStore.flush()
            do {
                let back = try await PreviousScanHold.putBack(store: store, projectID: projectID, roomID: roomID, at: Date())
                HVACScanMarkStore.forget(roomID)
                self.earlierScanWasKept = true
                AppLog.record("scan", "the earlier scan of the room is back after a capture that saved nothing vents=\(back?.vents.count ?? 0)")
            } catch {
                // Task 91 (audit H1): the set-aside stays on disk, and the next launch tries again.
                HVACScanMarkStore.forget(roomID)
                AppLog.record("scan", "the earlier scan could not be put back yet, it stays set aside: \(String(describing: error).prefix(200))")
            }
        }
        PendingScanRestore.register(task, for: roomID)
    }

    // MARK: - After the capture

    /// "Continue Anyway" on a scan whose room model may not line up, or "Continue" on a scan
    /// that could not be checked. The choice is recorded in scan-alignment.json, so everyone who
    /// reads the room or an export can see it. Returns true when placing is allowed afterwards.
    func recordChoiceToContinue() async -> Bool {
        guard case .complete(var completion) = phase, let document = completion.alignment else { return false }
        let outcome = await gate.recordChoice(for: document, projectID: projectID)
        guard case .complete = phase else { return false }
        completion.alignment = outcome.document
        completion.placementBlockMessage = outcome.blockMessage
        completion.choiceError = outcome.blockMessage
        phase = .complete(completion)
        if outcome.blockMessage == nil {
            AppLog.scan.notice("The user continued with a scan that did not pass the alignment check")
        }
        return outcome.blockMessage == nil
    }

    /// From the completion screen. Placing stays locked: when the new capture really starts, the lock is replaced by
    /// the lock of a running capture, and the check of the new scan decides after that.
    ///
    /// Task 91 (audit C2): since build 96 a vent tapped during the scan is saved the moment this screen loads, so the
    /// room may have annotations by now. The room is asked again (`prepare`): the vents tapped in this scan are renewed
    /// with it, and the guidance says so; anything else placed (a vent saved with its Vent button, say) sends the room to
    /// Scan as New Room, as before. Start asks once more.
    func scanAgain() {
        guard case .complete = phase else { return }
        cancelPositionCheck()
        // Task 91: the camera stops before the new capture, as when the annotation screen is closed with Scan Again.
        // Build 91 (2026-11-23 01:46): a Scan Again on a camera that still ran failed after 5 s with "lost its place"
        // while tracking was normal; the next try, on a stopped camera, worked. The new scan resets the session and
        // starts the camera afresh; the scan before is held and comes back if the new one saves nothing.
        releaseSession()
        captureService = makeCaptureService()
        lastSummary = nil
        positionCheckStartedByItself = false
        replacesExistingScan = true
        producedScanThatWasNotAccepted = true
        if captureService == nil {
            // No new capture can start, so the scan that was not accepted is all there is.
            releaseSessionIfThisFlowMustGiveItUp()
            phase = .failed(message: Self.message(for: ScanError.unsupportedDevice))
        } else {
            phase = .preparing
            Task { await self.prepare() }
        }
    }

    /// "Later" on the completion screen. Task 73: the session of the room ends and the camera
    /// stops (`SessionLifetimeRules`): no camera screen shows afterwards. The map saved with
    /// the scan brings the iPad back when "Place Samplers and Vents" opens the camera again.
    func closeAfterCompletion() {
        guard case .complete = phase else { return }
        cancelPositionCheck()
        // Task 80: the map is taken once more while the camera still runs, then the session ends.
        let roomSession = roomSession
        let projectID = projectID
        let roomID = roomID
        roomSession.beginClosingCameraScreen(.scanCompletionClosed, projectID: projectID, roomID: roomID)
    }

    /// "Check Position" on the completion screen. The check belongs to this screen: it is
    /// cancelled when the screen closes, and a cancelled check is no attempt.
    func startPositionCheck() {
        guard positionCheckTask == nil else { return }
        positionCheckTask = Task { [weak self] in
            await self?.tryAgainToVerifyFrame()
            self?.positionCheckTask = nil
        }
    }

    /// Task 83 (Eli's scan of 2026-11-24: the screen waited 4.5 minutes for a tap on Check Position that never came,
    /// then Scan Again dropped his tapped vent): when the completion screen shows a position to confirm, the check
    /// starts by itself, once per scan. The screen says to look around meanwhile; the button stays for another try.
    func startPositionCheckByItselfOnce() {
        guard !positionCheckStartedByItself, case .complete(let completion) = phase, completion.frameIsLost,
              completion.offersTryAgain, positionCheckTask == nil else { return }
        positionCheckStartedByItself = true
        AppLog.record("scan", "position check starts by itself on the completion screen")
        startPositionCheck()
    }

    /// Every way out of the completion screen ends a check that is still running.
    private func cancelPositionCheck() {
        guard let task = positionCheckTask else { return }
        task.cancel()
        positionCheckTask = nil
        AppLog.record("scan", "position check cancelled, its screen was closed")
    }

    /// What "Check Position" does. Call `startPositionCheck()` from a screen.
    func tryAgainToVerifyFrame() async {
        guard case .complete(let before) = phase, before.frameIsLost else { return }
        let message = await roomSession.prepareForPlacing(projectID: projectID, roomID: roomID)
        // Audit SCAN-8: the screen's state as it is now (the question "Is it the same room?" may have been answered
        // meanwhile); the check changes only its own fields.
        guard case .complete(var completion) = phase else { return }
        let held = sessionManager.worldFrameState == .held
        // Audit SCAN-5: only a check that gave up ends placing.
        let position = ScanRules.completionPosition(
            frameHeld: held, hasGivenUp: sessionManager.hasGivenUpOnFrame, holdsRoom: sessionManager.activeRoomID == roomID
        )
        completion.frameIsLost = !held
        completion.offersTryAgain = position.offersCheckPosition
        completion.warnings.removeAll { Self.frameMessages.contains($0) }
        if position.placingIsOver {
            // While "Check Position" is offered, the screen has its own text for it.
            completion.warnings.append(ScanRules.completionMessageWhenPlacingIsOver)
        }
        if held {
            completion.alignment = await gate.storedDocument(projectID: projectID, roomID: roomID) ?? completion.alignment
            completion.placementBlockMessage = message
        }
        phase = .complete(completion)
    }

    /// Task 111: the CO2 sensor was placed from this screen with the scan's own session, which goes on. The screen
    /// shows the iPad's place as the session has it now (a lock of the screen during placing, say), with no check of
    /// its own: Check Position, or the next camera screen, confirms it as before.
    func cameraScreenClosedBackHere() {
        guard case .complete(var completion) = phase else { return }
        let held = sessionManager.worldFrameState == .held
        let position = ScanRules.completionPosition(
            frameHeld: held, hasGivenUp: sessionManager.hasGivenUpOnFrame, holdsRoom: sessionManager.activeRoomID == roomID
        )
        AppLog.record("scan", "back on the completion screen after placing the co2 sensor held=\(held) holdsRoom=\(sessionManager.activeRoomID == roomID) \(sessionManager.sessionDescription)")
        guard completion.frameIsLost == held || completion.offersTryAgain != position.offersCheckPosition else { return }
        completion.frameIsLost = !held
        completion.offersTryAgain = position.offersCheckPosition
        completion.warnings.removeAll { Self.frameMessages.contains($0) }
        if position.placingIsOver {
            completion.warnings.append(ScanRules.completionMessageWhenPlacingIsOver)
        }
        phase = .complete(completion)
    }

    private static let frameMessages = [
        WorldFrameTexts.lostMessage, WorldFrameTexts.unverifiedMessage, WorldFrameTexts.givenUpMessage,
        WorldFrameTexts.verifyingMessage, ScanRules.completionMessageWhenPlacingIsOver,
    ]

    // MARK: - Result handling

    private func save(_ result: RoomCaptureResult) async {
        guard phase == .capturing || phase == .processing else { return }
        if phase == .capturing {
            // RoomPlan ended the capture by itself, for example because the scanned area got too
            // large. "Finish Room" was never tapped, so the frame of the scan is marked here.
            // Saving takes long enough for ARKit to take the marker in before the configuration changes.
            // Review 2 of task 100, finding B: the capture ended here, so the watch after a short inactive moment ends too.
            sessionManager.endInactiveMomentWatch()
            watchFrameDuringCapture()
            sessionManager.markScanFrame()
            recordEndOfCapture()
            hvacPipeline.pauseForProcessing()
        }
        phase = .processing
        do {
            // Nothing of a new scan is saved next to files of the previous one.
            let captureStarted = await captureTask?.value == true
            guard phase == .processing else { return }
            guard captureStarted else {
                throw ScanError.roomProcessingFailed(reason: "the capture ended before it had really started")
            }
            // A result is room data: a capture that ended before the moment of `runCapture`
            // removes the previous scan here.
            if !captureHadRoomData, ScanRules.removesPreviousScan(captureHasRoomData: false, captureDeliveredAResult: true) {
                guard await removePreviousScan(cancelling: nil) else { return }
                guard phase == .processing else { return }
            }
            let saver = ScanResultSaver(store: store)
            let capturedAt = Date()
            // Task 91 (audit H1): RoomPlan hands over an empty room, without an error, when it saw too little. With a scan
            // set aside that is a capture that saved nothing: the scan before comes back (`fail` puts it back). Review
            // finding 10: asked before the save, so the app ending meanwhile can't leave the empty scan as the newer one.
            if setAside != nil, ScanRules.foundNoRoom(ScanResultSaver.geometry(of: result, capturedAt: capturedAt)) {
                AppLog.record("scan", "the new scan found no walls and no floor, so the earlier scan comes back")
                throw ScanFailureCause.notEnoughScanned.scanError
            }
            let location = RoomLocationRecorder.shared.takeFix(for: locationAttemptID)
            locationAttemptID = nil
            let summary = try await saver.save(result, projectID: projectID, roomID: roomID, capturedAt: capturedAt, location: location)
            // The room has a scan now: it is no longer one that "Scan as New Room" made for nothing.
            roomWasCreatedForThisScan = false
            // Task b119, task 91: the new scan is saved, so the one before it and the vents tapped in it go for good.
            if let renewed = setAside {
                do {
                    try await PreviousScanHold.drop(store: store, projectID: projectID, roomID: roomID)
                } catch {
                    // The next launch drops it: the room's scan is newer than the setting aside.
                    AppLog.record("scan", "the earlier scan could not be dropped yet: \(String(describing: error).prefix(200))")
                }
                ventsRenewedLine = ScanRules.ventsRenewedLine(count: renewed.vents.count)
                if !renewed.vents.isEmpty { AppLog.record("scan", "vents tapped in the earlier scan renewed count=\(renewed.vents.count)") }
                setAside = nil
            }
            guard phase == .processing else { return }
            lastSummary = summary
            AppLog.record("scan", "found walls=\(summary.elementCounts.walls) doors=\(summary.elementCounts.doors) "
                + "openings=\(summary.elementCounts.openings) windows=\(summary.elementCounts.windows) objects=\(summary.elementCounts.objects)")
            sessionManager.runAnnotationConfiguration()
            // When the app was interrupted during the capture, the frame is unverified now. No
            // position check runs here: the screen says "Processing room scan...", so the user
            // does not know that he should look around, and an attempt he cannot help with
            // must not use up one of his attempts. The completion screen offers "Check Position".
            var frameKept = await sessionManager.waitForWorldFrame()
            #if DEBUG
            if debugTreatsFrameAsNotHeld {
                frameKept = false
            }
            #endif
            guard phase == .processing else { return }

            var warnings = Self.warnings(for: summary)
            var checked = alignmentDocument(for: summary, frameKept: frameKept)
            // Task 118 (the alignment audit's M4): the scan's own frame measured against the model it saved.
            let measured = await measureTheScanFrame(of: checked, geometry: summary.geometry)
            checked.scanFrameOffset = measured.offset
            checked.scanFrameMeasured = measured.outcome
            let alignment = await gate.record(checked, projectID: projectID)
            guard phase == .processing else { return }
            // Task 53: the map is taken while the capture is still alive, as the scan left it,
            // with the marker on the origin of the scan.
            await saveWorldMap()
            guard phase == .processing else { return }
            // RoomPlan's capture view keeps the camera picture to itself: a camera view that is
            // made while it is alive draws black. Measured on an iPad Pro (M4) with iPadOS 26.5
            // on 2026-09-28: black in 6 of 6 rounds with the capture view alive, a picture in
            // 6 of 6 with it let go and the configuration run once more. So both happen here,
            // in the order that was measured, before anything can open the annotation screen.
            captureService = nil
            var releasesCapture = true
            #if DEBUG
            releasesCapture = !debugKeepsCaptureAlive
            #endif
            let frameKeptAfterRelease = releasesCapture ? await sessionManager.releaseCaptureAndRunAnnotationAgain() : frameKept
            guard phase == .processing else { return }
            frameKept = frameKept && frameKeptAfterRelease
            // Task 129: the measured points of level surfaces next to the room. Copied here, worked out and written in
            // the background; the completion screen doesn't wait for them.
            LevelPointsRecorder.save(at: .endOfScan, sessionManager: sessionManager, store: store, projectID: projectID, roomID: roomID)
            // Audit SCAN-5: only a check that gave up ends placing; a frame that is only finding its place again
            // (restoring after the frames stalled) still offers Check Position.
            let position = ScanRules.completionPosition(
                frameHeld: frameKept, hasGivenUp: sessionManager.hasGivenUpOnFrame, holdsRoom: sessionManager.activeRoomID == roomID
            )
            let canCheckPosition = position.offersCheckPosition
            if position.placingIsOver {
                // The scan itself is saved. While "Check Position" is offered, the screen has
                // its own text for it.
                warnings.append(ScanRules.completionMessageWhenPlacingIsOver)
            }
            let question = await otherRoomQuestion(for: summary.geometry)
            guard phase == .processing else { return }
            hvacPipeline.resumeAfterProcessing()
            phase = .complete(ScanCompletion(
                warnings: warnings,
                alignment: alignment,
                placementBlockMessage: ScanRules.placementBlockMessage(for: alignment),
                frameIsLost: !frameKept,
                offersTryAgain: canCheckPosition,
                otherRoomQuestion: question,
                ventsRenewedLine: ventsRenewedLine
            ))
            AppLog.scan.info("Room scan saved with \(summary.geometry.surfaces.count, privacy: .public) surfaces and \(summary.geometry.objects.count, privacy: .public) objects")
        } catch {
            fail(with: error)
        }
    }

    /// Task 53: saves ARKit's map of the room next to the scan. A scan without a map is a scan
    /// as before: "Annotate in AR" is then available only until the session of the room ends.
    /// The controller saves it, and in this session saves it again when the map gets better.
    private func saveWorldMap() async {
        guard savesWorldMap else { return }
        await roomSession.saveWorldMap(at: .endOfScan, projectID: projectID, roomID: roomID)
    }

    // MARK: - Is it the same room

    /// After "Scan as New Room" the new room is named after the room the user came from. The
    /// app cannot know where he stood when he scanned, so it asks when the scan differs
    /// clearly from that room (`RoomResemblance`).
    private func otherRoomQuestion(for geometry: RoomGeometry) async -> String? {
        guard let origin = rescanOrigin,
              let before = try? await store.loadGeometry(projectID: projectID, roomID: origin.roomID) else {
            return nil
        }
        let differences = RoomResemblance.differences(between: before, and: geometry)
        guard !differences.isEmpty else { return nil }
        AppLog.record("scan", "the new scan differs from the room it was started from: \(differences.map(\.rawValue).joined(separator: ", "))")
        return RoomResemblance.question(originalName: origin.name)
    }

    /// "Same Room".
    func answerSameRoom() {
        guard case .complete(var completion) = phase else { return }
        completion.otherRoomQuestion = nil
        completion.renameError = nil
        phase = .complete(completion)
    }

    /// "Another Room". Returns true when the room has the new name.
    @discardableResult
    func answerAnotherRoom(named typed: String) async -> Bool {
        guard case .complete(var completion) = phase else { return false }
        do {
            // Task b110: one step of the store that changes the name and nothing else, so a location saved in the same
            // moment stays (`RoomRenaming`).
            guard case .renamed = try await RoomRenaming.rename(roomID, in: projectID, to: typed, store: store, now: Date()) else {
                completion.renameError = RoomResemblance.nameNotUsableMessage
                phase = .complete(completion)
                return false
            }
            guard case .complete(var saved) = phase else { return true }
            saved.otherRoomQuestion = nil
            saved.renameError = nil
            phase = .complete(saved)
            AppLog.record("scan", "the scan was given the name of another room")
            return true
        } catch {
            AppLog.scan.error("The room could not be renamed: \(String(describing: error), privacy: .public)")
            guard case .complete(var failed) = phase else { return false }
            failed.renameError = Self.message(for: error)
            phase = .complete(failed)
            return false
        }
    }

    // MARK: - The check of the scan

    /// Every scan gets a document, also when the check could not run. A room without one never
    /// allows placing.
    private func alignmentDocument(for summary: ScanSaveSummary, frameKept: Bool) -> ScanAlignmentDocument {
        let now = Date()
        guard summary.geometry.source == .roomPlan else {
            return .notChecked(roomID: roomID, at: now, reason: .simulatedCapture)
        }
        let samples: [ScanAlignmentSample]
        var nowHadDepth = false
        switch ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: frameKept, frameHeldThroughTheCapture: frameHeldThroughTheCapture) {
        case .notChecked:
            return .notChecked(roomID: roomID, at: now, reason: .frameNotHeld)
        case .captureOnly:
            // Task 91: the place was held all through the capture and lost only after Finish. The samples of the
            // capture were taken in its frame, with the room model of the same session: they are the evidence.
            samples = collector.samples
            AppLog.record("scan", "scan alignment from the capture only, the place was lost after Finish samples=\(samples.count)")
        case .captureAndNow:
            let afterSwitch = gate.liveSamples()
            lastSamplesAfterSwitch = afterSwitch
            nowHadDepth = afterSwitch.hadDepth
            samples = collector.samples + afterSwitch.samples
        }
        var result = ScanAlignmentCheck.evaluate(samples: samples, geometry: summary.geometry)
        samplesOfTheScansCheck = samples
        if result.depthSampleCount == 0, !nowHadDepth {
            result.reason = .noDepthData
        }
        #if DEBUG
        if let debugForcedVerdict {
            result.verdict = debugForcedVerdict
            // A verdict that is forced is forced as a whole: what was measured does not make it small.
            result.findingKind = debugForcedVerdict == .aligned ? nil : .serious
        }
        #endif
        let floor = result.floorOffsetMeters.map { String(format: "%.3f", $0) } ?? "none"
        AppLog.record("scan", "scan alignment \(result.verdict.rawValue): \(result.sourceDescription), walls=\(result.agreeingCount)/\(result.sampleCount) "
            + "directions=\(result.wallDirectionCount) floorSamples=\(result.floorSampleCount) floorOffset=\(floor) reason=\(result.reason?.rawValue ?? "none")")
        // What was taken for the floor, also when it was not judged, so that it can be told
        // later what the samples were.
        AppLog.record("scan", ScanAlignmentDirectionLines.floorLine("scan alignment floor", of: result))
        AppLog.record("scan", ScanAlignmentDirectionLines.heightsLine("scan alignment heights", of: samples, geometry: summary.geometry))
        // A finding that is quiet on the screen is still in the recording.
        AppLog.record("scan", ScanAlignmentDirectionLines.findingsLine("scan alignment findings", of: result))
        // One line per wall direction: which wall, what share lay on it, what share was asked.
        ScanAlignmentDirectionLines.record("scan", "scan alignment direction", of: result, judgedBy: .ofToday)
        AppLog.scan.info("Scan alignment: \(result.verdict.rawValue, privacy: .public), \(result.agreeingCount, privacy: .public) of \(result.sampleCount, privacy: .public) wall samples agree in \(result.wallDirectionCount, privacy: .public) directions, floor offset \(floor, privacy: .public) m from \(result.floorSampleCount, privacy: .public) samples, \(result.ignoredSampleCount, privacy: .public) samples not used, reason \(result.reason?.rawValue ?? "none", privacy: .public)")
        return ScanAlignmentDocument(roomID: roomID, checkedAt: now, result: result)
    }

    /// Task 118 (the alignment audit's M4): the scan's own depth samples (in the frame every raycast of the scan lies in)
    /// against the room model it saved. The recorder gets the full estimate either way; the offset is kept only when
    /// the estimate is strong, so that every later check of the room lines up with the scan's frame. Off the main thread:
    /// the capture keeps up to 12,000 samples.
    private func measureTheScanFrame(of document: ScanAlignmentDocument, geometry: RoomGeometry) async -> (offset: ScanFrameOffset?, outcome: ScanFrameMeasured) {
        let samples = samplesOfTheScansCheck
        samplesOfTheScansCheck = []
        guard document.notChecked == nil, document.result.depthSampleCount > 0 else {
            AppLog.record("scan", "scan frame against the room model: unmeasured (the check of the scan did not run on depth)")
            return (nil, .notMeasured)
        }
        let scan = document.result
        let measured = await Task.detached(priority: .utility) {
            ScanFrameOffset.measure(samples: samples, geometry: geometry, scan: scan)
        }.value
        AppLog.record("scan", measured.line)
        return (measured.offset, measured.outcome)
    }

    private func fail(with error: any Error) {
        discardLocationAttempt()
        AppLog.scan.error("Room scan failed: \(String(describing: error), privacy: .public)")
        if phase == .capturing || phase == .processing {
            captureTask?.cancel()
            releaseSession()
        } else {
            // For example camera access was refused after "Scan Again".
            releaseSessionIfThisFlowMustGiveItUp()
        }
        phase = .failed(message: Self.message(for: error))
        settleRoomAfterUnsavedScan()
    }

    private func discardLocationAttempt() {
        RoomLocationRecorder.shared.discardScan(locationAttemptID)
        locationAttemptID = nil
    }

    /// For every way out of the flow while no capture runs. A session that holds this room
    /// from an earlier, accepted scan is left alone, so opening the scan flow and leaving it
    /// again changes nothing. After "Scan Again" the session holds a scan that was not
    /// accepted, and nothing may be placed in that.
    private func releaseSessionIfThisFlowMustGiveItUp() {
        let mustRelease = ScanRules.releasesSessionWhenLeaving(
            sessionHoldsThisRoom: sessionManager.activeRoomID == roomID,
            flowProducedAScanThatWasNotAccepted: producedScanThatWasNotAccepted,
            captureIsRunning: false
        )
        if mustRelease {
            releaseSession()
        }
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
            ?? "The room scan could not be processed. Try scanning the room again."
    }
}

/// Task b119, review finding 2: the restores of earlier scans still running, by room. A new scan of
/// the room waits for its restore, so the restore never writes over a capture that has begun.
@MainActor
enum PendingScanRestore {
    private static var tasks: [UUID: Task<Void, Never>] = [:]
    /// Task 91 (audit H1): the put back of every scan set aside by a capture that ended with the app.
    private static var launch: Task<Void, Never>?

    static func settleAtLaunch(store: any ProjectStoring) {
        guard launch == nil else { return }
        launch = Task { @MainActor in
            let settled = await PreviousScanHold.settleAtLaunch(store: store, at: Date())
            if !settled.isEmpty { AppLog.record("scan", "scans set aside settled at launch rooms=\(settled.count)") }
        }
    }

    static func waitForLaunch() async {
        await launch?.value
    }

    static func task(for roomID: UUID) -> Task<Void, Never>? { tasks[roomID] }

    static func register(_ task: Task<Void, Never>, for roomID: UUID) {
        tasks[roomID] = task
        Task { @MainActor in
            await task.value
            if tasks[roomID] == task { tasks[roomID] = nil }
        }
    }

    static func wait(for roomID: UUID) async {
        while let task = tasks[roomID] {
            await task.value
            if tasks[roomID] == task { tasks[roomID] = nil }
        }
    }
}
