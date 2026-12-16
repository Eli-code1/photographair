import ARKit
import IndoorAirMapperCore
import Observation
import RealityKit
import UIKit

/// Owns the single ARSession of the app (spec §7, design decision D3).
///
/// RoomPlan, scene reconstruction, annotation placement, HVAC detection, and photo poses all use
/// `session`. Every position the app stores is expressed in the world coordinate frame that this
/// session had while the room was scanned. A second ARSession would have its own world origin,
/// and positions from the two would not line up.
///
/// Nothing outside this class may call `session.run` or `session.setWorldOrigin`
/// (see docs/AR-SESSION-RULES.md).
@MainActor
@Observable
final class ARSessionManager {
    /// Shown when `worldFrameState` is `lost`. Screens should show `frameMessage` instead,
    /// which has the right text for every state.
    static let worldFrameLostMessage = WorldFrameTexts.lostMessage

    static let markerName = "IndoorAirMapper.scanFrameOrigin"

    let session: ARSession
    /// Records the life of the app and what the session reports, at all times.
    let lifeRecorder: AppLifeRecorder

    /// Room whose coordinate frame the session currently holds.
    private(set) var activeRoomID: UUID?
    /// Goes up by one every time a room scan begins. Code that waits can tell with it whether
    /// the session still belongs to the scan it started with, also when the room is the same.
    @ObservationIgnored private(set) var scanGeneration = 0
    /// Task 129, review 1 minor 4 and review 2 minor 3: the scans begun of each room (`beginRoom`), not raised by a come
    /// back nor by a scan of another room, so work for a room's scan on disk can tell whether it is still the room's.
    @ObservationIgnored private var scansBegunByRoom: [UUID: Int] = [:]
    func scansBegun(of roomID: UUID) -> Int { scansBegunByRoom[roomID] ?? 0 }
    /// Task 129, review 2 important 1: what the position checks that passed since the scan measured (the worst of each),
    /// cleared wherever `hasPassedPositionCheck` is.
    @ObservationIgnored private(set) var passedChecksSinceTheScan = PassedChecksSinceTheScan()
    private(set) var worldFrameState: WorldFrameState = .notEstablished
    /// True when the position of the iPad in the room could not be confirmed in several
    /// attempts. Placing in AR is over for this room on this visit then; `endRoom` starts afresh.
    private(set) var hasGivenUpOnFrame = false
    /// True while an attempt to confirm the position runs (`ScanAlignmentGate.verifyFrame`).
    private(set) var isVerifyingFrame = false
    /// Task 80: true while `RoomSessionController.prepareForPlacing` runs its sequence of
    /// checks (`PositionCheckSequence`): the settle waits, the checks, and the quiet retries.
    /// The screen shows one line of status meanwhile and offers no Try again.
    private(set) var positionCheckSequenceRuns = false
    /// Task 80: whether the pose has been steady long enough for a check (`PoseSettling`).
    @ObservationIgnored private var settling = PoseSettling()
    /// Task 80: the vertical shift of what the camera view draws, in meters, up when positive
    /// (`TrueFloorShift`). Zero until a position check finds the floor off since the scan.
    private(set) var trueFloorShiftMeters: Double = 0
    /// Review S3 of task 108: how often the origin was moved by more than the quiet limits (a correction of the
    /// position check, or the marker putting it back), so the CO2 sensor's live readings start again after it.
    @ObservationIgnored private(set) var originMovesAboveTheQuietLimits = 0
    /// Review m1 of task 108: when the last position check passed, for the recorder line of a correction after it.
    /// Third round of task 112 (m-6): the rule of when it is forgotten lives in the package, tested there.
    @ObservationIgnored private var positionCheckPass = PositionCheckPassTime()
    /// Task 80: the record of the world map kept on disk for the room the session holds, nil
    /// when none was saved on this visit and none came with the come back.
    @ObservationIgnored private(set) var keptWorldMap: WorldMapRecord?
    @ObservationIgnored private var cameraScreensClosing = 0
    /// Task 80: saves the map again while a camera screen shows and the status improves
    /// (`RoomSessionController.watchWorldMapImprovement`).
    @ObservationIgnored private var worldMapWatch: Task<Void, Never>?
    /// What the last attempt to confirm the position found, for diagnostics.
    @ObservationIgnored private(set) var lastFrameVerification: ScanAlignmentResult?
    @ObservationIgnored private(set) var lastFrameVerificationOutcome: FrameVerificationOutcome?
    /// The rule that the last position check was judged by, for diagnostics.
    @ObservationIgnored private(set) var lastFrameVerificationRule: ScanAlignmentRule?
    /// True once a position check against the real room has passed for the scan the session
    /// holds. A scan that was called aligned by an older rule asks for that check once.
    private(set) var hasPassedPositionCheck = false
    /// The corrections that put the frame back since the room's scan, newest last, for diagnostics.
    var frameCorrections: [FrameCorrection] { correctionLedger.applied }
    /// Task 110, fault 1 of review 5: the corrections of this visit and the one still owed back (`FrameCorrectionLedger`).
    @ObservationIgnored private(set) var correctionLedger = FrameCorrectionLedger()
    /// Task 110: a confirmed correction moved the frame on this visit, so the true floor shift stays 0.
    @ObservationIgnored private(set) var correctionInForce = false
    /// Task 110: a come back puts the frame back within `ComeBackCorrection`'s limits (`-noComeBackCorrection` off).
    let correctsComeBacks = FrameCorrectionFeature.isEnabledForComeBacks(arguments: ProcessInfo.processInfo.arguments, isDebugBuild: AppBuild.isDebug)
    /// Task 110 (the review's success measures): what this come back measured.
    @ObservationIgnored private(set) var comeBackMeasures = ComeBackMeasures()
    /// Task 127 (A2, 4a): what the newest position check of this room's visit measured at its end, for the recorder's
    /// error at the spot. Nil until one ended; gone with the room.
    @ObservationIgnored private(set) var lastPositionCheckMeasured: PositionCheckMeasured?
    /// Task 118 (the flow audit's M2): how the frame was lined up by the last check that passed, kept with every position
    /// taken with the camera (`AnnotationProvenance.frameAlignment`). Nil before a check passed in this visit.
    @ObservationIgnored private(set) var frameAlignment: FrameAlignmentRecord?
    /// Task 118 (the alignment audit's S6): the floor the passed checks of this frame found; the shift is their median.
    @ObservationIgnored private var floorReadings = FloorReadings()
    /// Task 118 (the alignment audit's S7): the room counts as found once ARKit has held the match for a moment.
    @ObservationIgnored private var comeBackMatchSettling = RoomMatchSettling()
    @ObservationIgnored private var cameraJumpedSinceTheComeBackLooked = false
    /// Task 118 fourth review m2: at most two asks to look at the wall on the other side per visit; m3: each new ask gets
    /// a number, so the steady line shows it at once.
    @ObservationIgnored private(set) var asksForTheOtherWallThisVisit = 0
    @ObservationIgnored private(set) var verificationAskNumber = 0
    static let asksForTheOtherWallPerVisit = 2

    func noteTheAskForTheOtherWall() {
        asksForTheOtherWallThisVisit += 1
        verificationAskNumber += 1
    }
    /// When the come back of this visit began, also after a line up by corners started its own clock.
    @ObservationIgnored private var comeBackFirstStartedAt: TimeInterval?
    /// Task 110: true from Line Up by Corners until the corners found the room (or the visit ended).
    private(set) var isLiningUpByCorners = false
    /// After the corners lined the room up, the marker is set on the new origin. That waits for a
    /// camera frame that was captured after the change. This is the time of the change.
    @ObservationIgnored private var markerIsDueSince: TimeInterval?
    /// Task 114: where the marker should read (`FrameMarkerKeeper`). A come back correction moves what it expects, so
    /// the keeper never puts the origin back over the correction, and a take-back lands exactly on the frame before.
    @ObservationIgnored private(set) var markerKeeper = FrameMarkerKeeper()
    /// The timestamp of the camera frame that was the newest when the app last moved the
    /// world origin. Frames up to it show the room in the frame of before.
    @ObservationIgnored private var originChangedAtFrameTime: TimeInterval?
    var frameCorrectionsTakenBack: Int { correctionLedger.takenBack }
    /// What the app needs to see next during a position check, for `frameMessage`.
    private(set) var verificationRequest: WorldFrameTexts.Request?
    /// Set while placing is not allowed for a reason other than tracking, with the text for the user.
    private(set) var placementBlockMessage: String?
    private(set) var trackingQuality: TrackingQuality = .unknown
    /// What to tell the user when the iPad has trouble knowing where it is, nil for nothing:
    /// one short sentence that says what to do (`PositionSensingAdvice`, the one place for
    /// these texts). Nil while everything is fine, and nil for trouble that lasted less than
    /// 1.5 seconds. The name is kept for the screens that read it.
    private(set) var trackingMessage: String?
    @ObservationIgnored private var positionSensingWatch = PositionSensingWatch()
    private(set) var meshAnchorCount = 0
    private(set) var worldMappingStatusDescription = ARSessionStatus.noFrameDescription
    /// The mapping status of the last readings, newest last (task 53). The map of a scan is
    /// judged by the weakest of them (`takeWorldMap(for:)`).
    @ObservationIgnored private(set) var recentWorldMapping: [WorldMappingStatus] = []
    static let recentWorldMappingReadings = 10
    /// Task 53: the room whose saved map the session was started from on this visit, nil for
    /// a session that a scan started. Positions placed in it are recorded as placed after the
    /// room was found again.
    private(set) var comeBackRoomID: UUID?
    /// When the session was started from the map.
    @ObservationIgnored private var comeBackStartedAt: TimeInterval?
    /// When ARKit found the room, in seconds since the start. Nil while it looks.
    @ObservationIgnored private(set) var comeBackFoundAfterSeconds: TimeInterval?
    /// Review of task 110, minor 7: set when the corners set the room (not the saved map), with the seconds since the
    /// come back began, for the self test.
    @ObservationIgnored private(set) var cornersSetTheRoomSinceComeBackSeconds: TimeInterval?
    /// True once a frame of the visit contained the marker of the map.
    @ObservationIgnored private(set) var comeBackMarkerSeen = false
    @ObservationIgnored private var comeBackLastTracking: TrackingCondition?
    /// The tracking states of the visit until the room was found, for the recording.
    @ObservationIgnored private(set) var comeBackTrackingStates: [TrackingCondition] = []

    /// False while the camera is off, also when the session stopped by itself. The last frame
    /// stays readable then, but it is old. Whether the camera delivers frames right now is
    /// `isCameraLive`.
    @ObservationIgnored private var isRunning = false
    /// True from the start of a room scan until the configuration is changed at its end.
    @ObservationIgnored private var isCapturing = false
    /// When the session was last run, by the app or by RoomPlan, or the app became active.
    /// Frames captured after it are fresh (`CameraLiveness`).
    @ObservationIgnored private var lastRunTime: TimeInterval = 0
    @ObservationIgnored private var freshFramesSeenSinceLastRun = false
    /// Task 64: whether the last reset for a new scan dropped the map of a come back. Nil before
    /// the first reset.
    @ObservationIgnored private(set) var lastScanResetDroppedWorldMap: Bool?
    /// True while the session has stopped although the app did not stop it.
    @ObservationIgnored private var cameraStoppedByItself = false
    @ObservationIgnored private var isAppActive = true
    /// Task 83: the app went inactive during a scan; whether it counts is decided when it comes back.
    @ObservationIgnored private var inactiveDuringCapture = false
    /// Task 83: a frame taken after the app went inactive during a scan was seen, so the camera kept running.
    @ObservationIgnored private var framesKeptComingWhileInactive = false
    /// Task 83: when the app went inactive during a scan (system uptime, the clock of frame timestamps).
    @ObservationIgnored private var inactiveSince: TimeInterval = 0
    /// Audit SCAN-3 (task 100): after a moment the app was inactive during a scan that no poll saw, the frames are
    /// watched until this time (system uptime): a stall before then makes the moment an interruption.
    @ObservationIgnored private var inactiveMomentWatchUntil: TimeInterval?
    /// Review of task 100, item 2: when the watch last looked (the return's read is the first look).
    @ObservationIgnored private var inactiveMomentLastLook: TimeInterval = 0
    @ObservationIgnored private var frameGenerationState = FrameGenerationState()
    /// Finds breaks in the camera pose between two frames that follow each other.
    @ObservationIgnored private var jumpDetector = CameraJumpDetector()
    /// True from a break in the camera pose until the marker was read the next time.
    @ObservationIgnored private var cameraJumpedSinceLastReading = false
    /// When everything is read the next time. The camera pose is read on every pass.
    @ObservationIgnored private var nextFullReadingTime: TimeInterval = 0
    /// True once the session has been started at least once since the app launched.
    @ObservationIgnored private var hasRunBefore = false
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var lifecycleObservers: [any NSObjectProtocol] = []
    /// The capture of the room whose frame the session holds, kept alive on purpose.
    ///
    /// Measured on an iPad Pro (M4) with iPadOS 26.5: when a RoomCaptureView that was made with
    /// the shared ARSession is released, the session stops delivering frames within a second.
    /// No callback reports it, the last frame stays readable with tracking "normal", and a
    /// camera view opened afterwards is black. So the capture lives as long as the session of
    /// its room. It is released only where the camera is switched off or reset anyway.
    @ObservationIgnored private var heldCapture: AnyObject?
    /// The camera view of the room, kept from the first opening of the annotation screen
    /// until the room ends or a new scan begins (`RoomCameraView` in the package).
    ///
    /// Measured on the owner's iPad Pro 12.9 on 2026-09-28, in two rooms: about one second
    /// after the annotation screen was closed the session stopped delivering frames. Its
    /// camera view was the only RealityKit view on the session and went with the screen, the
    /// way the capture view did before it was kept.
    @ObservationIgnored private var heldCameraView: ARView?
    /// How many camera views were made since the app launched, for the recording.
    @ObservationIgnored private(set) var cameraViewsMade = 0
    /// True once the picture of the kept camera view was found black (`CameraPictureWatch`).
    /// The next opening of the annotation screen shows the app's own picture at once.
    @ObservationIgnored private var heldCameraViewIsBlack = false
    /// How the annotation screen draws the camera picture when RealityKit's is black, nil for
    /// not at all (`OwnCameraPicture`). Debug builds take it from the launch arguments.
    @ObservationIgnored var ownPictureWay: OwnCameraPicture.Way? = ARSessionManager.ownPictureWayAtLaunch
    /// Debug builds only: the app's own picture from the start (`-ownPictureAlways`).
    @ObservationIgnored var drawsOwnPictureAlways = false

    // World frame monitoring. The decisions are made by `WorldFrameStateMachine` in the package.
    @ObservationIgnored private var frameMachine = WorldFrameStateMachine()
    /// An anchor placed on the world origin of the scan. ARKit keeps it in its real place, so
    /// its transform shows where the origin of the scan is in the current frame.
    @ObservationIgnored private var frameMarker: ARAnchor?
    @ObservationIgnored private var lastFrameTime: TimeInterval = 0
    /// How far the marker was from the origin in the last reading, for diagnostics.
    @ObservationIgnored private(set) var lastMarkerDeviation: WorldFrameDeviation?
    #if DEBUG
    /// Called for every reading of the marker, with the state before the reading and what was
    /// done about it. The device self test prints these, so the real noise of the marker is known.
    @ObservationIgnored var onMarkerReading: ((WorldFrameDeviation, WorldFrameState, WorldFrameAction) -> Void)?
    #endif

    /// Spec §8 check. False in the simulator and on iPads without LiDAR.
    static var isLiDARSupported: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
    }

    init() {
        session = ARSession()
        lifeRecorder = AppLifeRecorder(session: session)
        #if DEBUG
        drawsOwnPictureAlways = ProcessInfo.processInfo.arguments.contains(OwnCameraPicture.alwaysArgument)
        #endif
        observeAppLifecycle()
    }

    /// The same as `currentFrameWhileRunning`: nil while the camera delivers no frames. The
    /// name is kept for code that was written before the newest frame had to be checked.
    var currentFrame: ARFrame? {
        currentFrameWhileRunning
    }

    // MARK: - Is the frame verified

    /// THE condition for drawing markers of annotations in AR and for storing a camera pose
    /// (docs/AR-SESSION-RULES.md rule 11). True only while the session runs, holds the frame
    /// of a room, and that frame is verified (`worldFrameState == .held`).
    ///
    /// False while the frame is being put back, and false after anything that can move ARKit's
    /// map against the real room (the camera was off, the app was in the background, ARKit
    /// relocalized, tracking was lost), until live samples of the walls and the floor agree
    /// with the saved room model again. While it is false, a marker would be drawn at a wrong
    /// place and a camera pose would be in an unknown frame.
    ///
    /// It says nothing about the alignment lock and about tracking at this moment. For storing
    /// a position, `isPlacementAllowed` is the condition. It is never true while this is false.
    /// A screen of one room uses `isFrameVerified(for:)`, which also checks the room.
    var isFrameVerified: Bool {
        PlacementPolicy.isFrameVerified(
            frameState: worldFrameState,
            isSessionRunning: isCameraLive,
            sessionHoldsThisRoom: activeRoomID != nil
        )
    }

    /// Which frame the session is in: the room, the scan, and the verification of the frame
    /// (`FrameGenerationState`). A position that waits in a form keeps the token of the moment
    /// it was found (`frameGeneration.token(for:)`) and is compared again when it is stored.
    /// Read-only, and reading changes nothing. The stored state is brought up to date on every
    /// change of the state of the frame and on every pass of the monitor. What is returned is
    /// that state as it would be after one more look at the session, so it is current at the
    /// moment it is read.
    var frameGeneration: FrameGenerationState {
        var current = frameGenerationState
        current.observe(roomID: activeRoomID, scanGeneration: scanGeneration, isFrameVerified: isFrameVerified)
        return current
    }

    private func observeFrameGeneration() {
        let before = frameGenerationState
        frameGenerationState.observe(roomID: activeRoomID, scanGeneration: scanGeneration, isFrameVerified: isFrameVerified)
        if frameGenerationState.verificationEpoch != before.verificationEpoch {
            AppLog.record("ar", "frame verified, verification \(frameGenerationState.verificationEpoch) of scan \(scanGeneration)")
        }
    }

    /// `isFrameVerified` for the screen of one room: false when the session holds another room.
    func isFrameVerified(for roomID: UUID) -> Bool {
        activeRoomID == roomID && isFrameVerified
    }

    /// The pose of the camera in the frame of the scan of `roomID`, for example for a photo.
    /// Nil while the frame is not verified or tracking is not usable. Store nil then, never a
    /// pose from `session.currentFrame` directly.
    func verifiedCameraTransform(for roomID: UUID) -> simd_float4x4? {
        guard isFrameVerified(for: roomID), let frame = currentFrameWhileRunning else { return nil }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        guard isSamplingAllowed(tracking: tracking) else { return nil }
        // Audit ANNO-2: in the scan's numbers, as every position placed on the visit.
        return TrueFloorShift.inTheScan(pose: frame.camera.transform, shiftMeters: trueFloorShiftMeters)
    }

    /// What to tell the user about the coordinate frame, nil when there is nothing to tell.
    /// Task 80: on a come back it is the one line of status, one at a time: finding the room,
    /// checking the walls (settling, checking, checking again quietly), look around slowly or
    /// point at the floor when the check asks for it, nothing once placing is allowed.
    var frameMessage: String? {
        guard let activeRoomID else { return nil }
        if isFindingRoom(activeRoomID) {
            return RoomFindingTexts.lookAround
        }
        if isConfirmingPosition {
            return WorldFrameTexts.verifyingMessage(asking: isVerifyingFrame ? verificationRequest : nil)
        }
        return WorldFrameTexts.message(for: worldFrameState, hasGivenUp: hasGivenUpOnFrame)
    }

    /// Task 80: true while the position is being confirmed, from the first settle wait to the
    /// end of the quiet retries (`positionCheckSequenceRuns`), and during any single check.
    var isConfirmingPosition: Bool {
        isVerifyingFrame || positionCheckSequenceRuns
    }

    /// Whether "Try Again" (`RoomSessionController.prepareForPlacing`) can help. Not while the
    /// checks run on their own.
    var offersTryAgainForFrame: Bool {
        guard activeRoomID != nil, !isConfirmingPosition else { return false }
        return WorldFrameTexts.offersTryAgain(for: worldFrameState, hasGivenUp: hasGivenUpOnFrame)
    }

    /// Whether a position may be determined for the check of the frame itself. Such samples
    /// are compared with the saved room model and thrown away.
    func isVerificationSamplingAllowed(tracking: TrackingCondition) -> Bool {
        // Task 110: while the room is lined up by two corners, the walls are sampled to tell the matches apart.
        if isLiningUpByCorners { return tracking == .normal && isCameraLive }
        return PlacementPolicy.isVerificationSamplingAllowed(tracking: tracking, frameState: worldFrameState, isSessionRunning: isCameraLive)
    }

    /// Only `ScanAlignmentGate.verifyFrame` calls these two.
    /// During a position check: what the app needs to see next.
    func frameVerificationAsks(for request: WorldFrameTexts.Request?) {
        if verificationRequest != request {
            verificationRequest = request
            AppLog.record("ar", "position check asks: \(request?.rawValue ?? "to look around slowly")")
        }
    }

    func frameVerificationBegan() {
        verificationRequest = nil
        isVerifyingFrame = true
        AppLog.record("ar", "position check began \(sessionDescription)")
    }

    // MARK: - Task 80: settle, check, check again quietly

    /// Only `RoomSessionController.prepareForPlacing` calls these two, around its sequence.
    func positionCheckSequenceBegan() {
        guard !positionCheckSequenceRuns else { return }
        positionCheckSequenceRuns = true
        AppLog.record("ar", "position check sequence began \(sessionDescription)")
    }

    func positionCheckSequenceEnded() {
        guard positionCheckSequenceRuns else { return }
        positionCheckSequenceRuns = false
        AppLog.record("ar", "position check sequence ended \(sessionDescription)")
    }

    /// True when tracking has been normal and no correction of the origin above the quiet
    /// limits has landed for `PoseSettling.settleSeconds` (`PoseSettling`).
    var isPoseSettled: Bool {
        settling.isSettled(at: ProcessInfo.processInfo.systemUptime)
    }

    /// Task 108: when the pose's steady run of now began, nil while tracking is not normal. The position check samples
    /// while the pose settles and keeps only the samples of this run.
    var poseSteadyRunBegan: TimeInterval? { settling.steadyRunBegan }

    /// Task 108: how long the pose has been steady, for the recording.
    func poseSteadySeconds(at time: TimeInterval) -> TimeInterval? { settling.steadySeconds(at: time) }

    /// Suspends until the pose is settled. Returns false when it did not settle within
    /// `PoseSettling.longestWaitSeconds`, or when the session moved on meanwhile (another room,
    /// a new scan, the frame no longer unverified, the camera off).
    func waitForSettledPose() async -> Bool {
        let room = activeRoomID
        let generation = scanGeneration
        let started = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled, activeRoomID == room, scanGeneration == generation, worldFrameState == .unverified, isRunning {
            let now = ProcessInfo.processInfo.systemUptime
            if settling.isSettled(at: now) {
                AppLog.record("ar", "pose settled: steady for \(String(format: "%.1f", settling.steadySeconds(at: now) ?? 0)) s, waited \(String(format: "%.1f", now - started)) s")
                return true
            }
            if now - started >= PoseSettling.longestWaitSeconds {
                AppLog.record("ar", "pose did not settle within \(Int(PoseSettling.longestWaitSeconds)) s, the check begins anyway \(sessionDescription)")
                return false
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The scan of the room was called aligned by a rule that is no longer trusted
    /// (`ScanRules.needsPositionCheckBeforePlacing`). The frame becomes unverified, so nothing
    /// can be placed until the position is confirmed against the real room.
    func requirePositionCheck() {
        guard activeRoomID != nil, !hasPassedPositionCheck else { return }
        AppLog.record("ar", "position check asked for: the scan was checked by an older rule \(sessionDescription)")
        handle(.positionCheckRequired)
    }

    // MARK: - Putting the frame back

    /// "Put the frame back" is switched off until the walk test has shown on the device that
    /// a correction with a turn lands where it should. While it is off, a position check says
    /// what it found and the user is told, and nothing moves the frame but the marker.
    /// Switched on by the launch argument `-putFrameBack` (debug builds only, for the self test: audit APP-5).
    private(set) var putsFrameBack = FrameCorrectionFeature.isEnabled(arguments: ProcessInfo.processInfo.arguments, isDebugBuild: AppBuild.isDebug)

    /// Moves the world origin so that what the camera sees lies on the saved room model
    /// (`FrameCorrectionEstimator`). Only `ScanAlignmentGate.verifyFrame` calls this, and only
    /// while the frame is unverified. The frame stays unverified: a position check with new
    /// evidence has to pass afterwards, or the correction is taken back
    /// (`takeFrameCorrectionBack`). Returns false when nothing was changed.
    ///
    /// This, `takeFrameCorrectionBack`, and the monitor are the only places that call
    /// `setWorldOrigin`. What they hand in comes from `WorldOriginChange` in the package.
    ///
    /// Task 110: `forComeBack` is the come back's correction within `ComeBackCorrection`'s limits, on by default.
    func putFrameBack(_ correction: FrameCorrection, forComeBack: Bool = false) -> Bool {
        guard forComeBack ? correctsComeBacks : putsFrameBack else { return false }
        // Task 114: the keeper expects the marker where the correction puts it, from this move on.
        guard let applied = markerKeeper.applying(correction, markerReads: markerReading),
              moveOrigin(by: applied.change, why: correction.recordLine, keeper: applied.keeper) else { return false }
        correctionLedger.correctionApplied(correction, keptByTheMarkerKeeper: true)
        correctionInForce = false
        return true
    }

    /// Task 110: the check after a correction passed, so it stays.
    func frameCorrectionWasConfirmed(_ correction: FrameCorrection) {
        // Task 118: the floor readings so far were taken in the frame before the correction.
        floorReadings = FloorReadings()
        correctionLedger.confirmed()
        markerKeeper.confirmed()
        correctionInForce = true
        let isTheComeBacks = comeBackMeasures.correction == correction
        if isTheComeBacks { comeBackMeasures.correctionConfirmed = true }
        AppLog.record("ar", (isTheComeBacks ? "come back correction confirmed " : "frame correction confirmed ")
            + "\(ComeBackCorrection.sizeText(correction)) \(sessionDescription)")
    }

    /// Task 110, fault 1: no position check may judge a frame that still carries a correction nobody confirmed.
    var owesACorrectionTakeBack: Bool {
        correctionLedger.blocksAPositionCheck
    }

    /// Task 110, fault 1: takes an owed correction back as soon as the session is in a state for it. Called by the
    /// monitor on every full reading and before a position check begins.
    func takeBackOwedCorrectionIfPossible() {
        guard let owed = correctionLedger.owed else { return }
        switch correctionLedger.takeBack(isCameraLive: isCameraLive, frameState: worldFrameState) {
        case .nothingOwed:
            correctionLedger.originWasLost()
            AppLog.record("ar", "owed correction dropped: the corrected origin is gone (frame \(worldFrameState.rawValue)) " + owed.recordLine)
        case .waitForTheSession:
            break
        case .takeBackNow(let correction):
            if moveOriginTakingBack(correction, why: "owed correction taken back: " + correction.recordLine) {
                correctionLedger.tookBack()
                correctionInForce = false
                if comeBackMeasures.correction == correction { comeBackMeasures.correctionConfirmed = false }
            }
        }
    }

    /// Puts the world origin where it was before `correction`, because the check that
    /// followed did not confirm it.
    ///
    /// Task 110, fault 1 of review 5: when the session refuses the take-back now (the camera is off, the frame is being
    /// put back onto the marker), the correction is owed and taken back as soon as it can be
    /// (`takeBackOwedCorrectionIfPossible`); no check runs meanwhile.
    ///
    /// Review of task 110, should-fix 1: `generation` is the frame the correction was made in. A check that ends after a
    /// new frame began (Find the Room, Line Up by Corners) has nothing left to take back: the run that began the new
    /// frame threw its correction away. Then nothing moves, nothing is owed, and this returns true (the frame no longer
    /// carries it).
    @discardableResult
    func takeFrameCorrectionBack(_ correction: FrameCorrection, madeInGeneration generation: Int) -> Bool {
        guard correctionLedger.isOfTheFrame(generation) else {
            AppLog.record("ar", "frame correction not taken back: a new run of the session began a new frame since "
                + "(generation \(generation), now \(scanGeneration)), so nothing carries it " + correction.recordLine)
            if comeBackMeasures.correction == correction, comeBackMeasures.correctionConfirmed == nil { comeBackMeasures.correctionConfirmed = false }
            return true
        }
        let line = "frame correction taken back: " + correction.recordLine
        guard moveOriginTakingBack(correction, why: line) else {
            correctionLedger.mustTakeBack(correction, madeInGeneration: generation)
            AppLog.record("ar", "frame correction owed: the take-back was refused, it follows when the session allows it " + correction.recordLine)
            return false
        }
        correctionLedger.tookBack()
        correctionInForce = false
        if comeBackMeasures.correction == correction { comeBackMeasures.correctionConfirmed = false }
        return true
    }

    /// Task 114: takes the correction in force back, from what the marker reads now (`FrameMarkerKeeper.takingBack`),
    /// so the frame is exactly the one before the correction whatever ARKit or the keeper did meanwhile. When the
    /// keeper no longer holds it (a new marker was set since, which only a debug path does), the origin moves by the
    /// inverse of the correction, as before task 114.
    private func moveOriginTakingBack(_ correction: FrameCorrection, why line: String) -> Bool {
        guard let takeBack = markerKeeper.takeBack(correction, markerReads: markerReading) else {
            AppLog.record("ar", "origin not moved, the take-back can't be handed to the session (\(line)) \(sessionDescription)")
            return false
        }
        return moveOrigin(by: takeBack.change, why: takeBack.byItsInverse ? line + " (by its inverse)" : line, keeper: takeBack.keeper)
    }

    /// What the marker reads in the newest frame, nil when it can't be read (no marker, no live frame, tracking not
    /// normal, or a frame from right after the app's own move of the origin, review must-fix 1). The keeper's own
    /// numbers stand in for a reading that is nil (`FrameMarkerKeeper.reading`).
    private var markerReading: simd_float4x4? {
        guard let frameMarker, let frame = currentFrameWhileRunning else { return nil }
        return FrameMarkerKeeper.reading(
            of: frame.anchors.first(where: { $0.identifier == frameMarker.identifier })?.transform,
            frameTime: frame.timestamp, originMovedAtFrameTime: originChangedAtFrameTime,
            trackingAllowsReading: ARSessionStatus.condition(of: frame.camera.trackingState).allowsReadingAnchors
        )
    }

    /// For the device self test's lines: how far the marker in the newest frame is from where the keeper expects it
    /// (review minor 1: after the self test's shift or a correction the marker no longer reads on the origin).
    var markerOffWhereTheKeeperExpectsIt: WorldFrameDeviation? {
        guard let frameMarker, let frame = session.currentFrame,
              let marker = frame.anchors.first(where: { $0.identifier == frameMarker.identifier }) else { return nil }
        return markerKeeper.deviation(markerReads: marker.transform)
    }

    /// Moves the origin by `change` and, once it moved, the keeper expects the marker as `keeper` says.
    private func moveOrigin(by change: simd_float4x4, why line: String, keeper: FrameMarkerKeeper) -> Bool {
        guard isCameraLive, activeRoomID != nil, worldFrameState == .unverified, frameMarker != nil,
              let checked = WorldOriginChange.checked(change), let frame = currentFrameWhileRunning else {
            AppLog.record("ar", "origin not moved, the session is not in a state for it (\(line)) \(sessionDescription)")
            return false
        }
        // Task 114: the marker stays where it is for the whole visit; the keeper expects it where the move puts it.
        // Before, the marker went and a new one was set on the moved origin 0.2 s later, and the keeper held nothing
        // in between.
        session.setWorldOrigin(relativeTransform: checked)
        markerKeeper = keeper
        originChangedAtFrameTime = frame.timestamp
        // Review must-fix 1: the marker isn't read from this frame again (`checkWorldFrame` waits for a newer one, and
        // for `FrameMarkerKeeper.staleSecondsAfterAnOriginMove`).
        lastFrameTime = frame.timestamp
        originMovesAboveTheQuietLimits += 1
        jumpDetector.appChangedTheFrame(atFrameTime: frame.timestamp, by: .movingTheOrigin)
        cameraJumpedSinceLastReading = false
        handle(.framePutBack)
        AppLog.record("ar", line)
        AppLog.ar.info("World origin moved: \(line, privacy: .public)")
        return true
    }

    #if DEBUG
    /// For the device self test only (`-selfTestShiftFrame`): moves the frame by a known
    /// amount, the way a map of ARKit that moved would, and leaves the frame unverified. The
    /// correction that the position check comes back with can then be compared with it.
    func debugShiftFrame(by change: simd_float4x4) -> Bool {
        handle(.positionCheckRequired)
        return moveOrigin(by: change, why: "self test moved the frame by a known amount",
                          keeper: markerKeeper.moving(by: change, markerReads: markerReading))
    }
    #endif

    /// True for a camera frame that was captured after the app last moved the world origin.
    /// Samples from an older frame are in the frame of before.
    func isFromAfterTheLastOriginChange(frameTime: TimeInterval) -> Bool {
        // Second review of task 114, minor 3: the same 0.2 s as the keeper, so no sample lands under the stamp of a frame
        // it wasn't taken in (`AppOriginMove`).
        AppOriginMove.mayTakeDepthSamples(frameTime: frameTime, originMovedAtFrameTime: originChangedAtFrameTime)
    }

    /// Sets the marker on the origin the corners gave once a camera frame from after the change has arrived.
    private func setMarkerAnewIfDue() {
        guard let since = markerIsDueSince, let frame = currentFrameWhileRunning,
              frame.timestamp > since + FrameVerificationRules.secondsUntilTheMarkerIsSetAnew else {
            return
        }
        markerIsDueSince = nil
        markScanFrame()
        correctionLedger.markerWasSetAnew()
    }

    /// What the frame of the session is right now. Samples for a check carry it, and samples
    /// with different stamps are never judged together (`FrameVerificationAttempt`).
    var frameStamp: FrameStamp {
        FrameStamp(
            scanGeneration: scanGeneration,
            verificationEpoch: frameGenerationState.verificationEpoch,
            disturbance: frameMachine.disturbances
        )
    }

    /// Only an attempt that passed or failed counts toward the limit of attempts. One that
    /// could not run (no depth, no room model) or was broken off does not. `measuredUnder` is
    /// the stamp of the samples: a result for a frame that has changed since is not taken.
    /// `rule` is the rule the result was judged by, for the lines of the recording.
    /// Returns true when the check passed and counted: the frame is held after it (task 129, review 3, minor 2).
    @discardableResult
    func frameVerificationEnded(
        outcome: FrameVerificationOutcome,
        result: ScanAlignmentResult?,
        measuredUnder: FrameStamp? = nil,
        judgedBy rule: ScanAlignmentRule? = nil
    ) -> Bool {
        var counted = false
        isVerifyingFrame = false
        verificationRequest = nil
        lastFrameVerification = result
        lastFrameVerificationOutcome = outcome
        lastFrameVerificationRule = rule
        let floor = result?.floorOffsetMeters.map { String(format: "%.3f", $0) } ?? "none"
        AppLog.record("ar", "position check \(outcome.rawValue): \(result?.sourceDescription ?? "no samples"), "
            + "verdict=\(result?.verdict.rawValue ?? "none") "
            + "reason=\(result?.reason?.rawValue ?? "none") walls=\(result?.agreeingCount ?? 0)/\(result?.sampleCount ?? 0) "
            + "directions=\(result?.wallDirectionCount ?? 0) floorSamples=\(result?.floorSampleCount ?? 0) floorOffset=\(floor)")
        if let result {
            AppLog.record("ar", ScanAlignmentDirectionLines.floorLine("position check floor", of: result))
            AppLog.record("ar", ScanAlignmentDirectionLines.findingsLine("position check findings", of: result))
        }
        if let result, let rule {
            ScanAlignmentDirectionLines.record("ar", "position check direction", of: result, judgedBy: rule)
        }
        if outcome.countsAsAttempt {
            handle(.physicalVerification(passed: outcome == .passed, disturbance: measuredUnder?.disturbance))
        }
        if outcome == .passed, worldFrameState == .held {
            counted = true
            hasPassedPositionCheck = true
            // Task 129, review 2: its floor now, its estimate when the gate has worked it out (`passedCheckWasMeasured`).
            passedChecksSinceTheScan.passed(floorChangeMeters: result.flatMap { $0.floorWasJudged ? $0.floorChangeSinceScanMeters : nil })
            positionCheckPass.passed(at: ProcessInfo.processInfo.systemUptime)
            if let result {
                // Task 118 (the alignment audit's S6): the median of the floor the passed checks of this frame found.
                if result.passes, result.floorWasJudged, let change = result.floorChangeSinceScanMeters {
                    floorReadings.add(change)
                }
                let shift = correctionInForce ? 0 : floorReadings.shift
                if shift != trueFloorShiftMeters {
                    trueFloorShiftMeters = shift
                }
                AppLog.record("ar", "true floor: drawn things shifted by \(String(format: "%.3f", shift)) m "
                    + "(floor since the scan \(result.floorChangeSinceScanMeters.map { String(format: "%.3f", $0) } ?? "not compared"), "
                    + "median of \(floorReadings.values.count) readings \(floorReadings.median.map { String(format: "%.3f", $0) } ?? "none"), "
                    + "frame corrected \(correctionInForce))")
            }
            if comeBackRoomID != nil, comeBackMeasures.placingOpenedAfterSeconds == nil, let started = comeBackFirstStartedAt {
                comeBackMeasures.placingOpenedAfterSeconds = ProcessInfo.processInfo.systemUptime - started
                AppLog.record("ar", comeBackMeasures.recordLine)
            }
        }
        return counted
    }

    // MARK: - Is the camera on

    /// THE check whether the newest frame shows what the camera sees now. Everything that
    /// reads a frame for tracking, for a raycast, or for a pose goes through it, because a
    /// session that stopped keeps its last frame readable with tracking "normal".
    var isCameraLive: Bool {
        isRunning && CameraLiveness.isLive(newestFrameAgeSeconds: newestFrameAgeSeconds)
    }

    /// False when the camera is off, whoever switched it off. While the session holds a room,
    /// `RoomSessionController.prepareForPlacing` runs the session again then.
    var isCameraRunning: Bool {
        isRunning
    }

    // MARK: - Tracking

    /// Tracking as the newest frame reports it, with the reason when it is limited.
    /// "No frame" while the camera delivers none.
    var trackingCondition: TrackingCondition {
        currentFrameWhileRunning.map { ARSessionStatus.condition(of: $0.camera.trackingState) } ?? .noFrame
    }

    /// True only when a position determined now is in the coordinate frame of the scan: the
    /// session runs, the frame is held, nothing blocks placing, and tracking is usable
    /// (`PlacementPolicy`). Reads the newest frame, not the polled value.
    var isPlacementAllowed: Bool {
        isPlacementAllowed(tracking: trackingCondition)
    }

    /// The same decision for a tracking condition the caller has already read from a frame,
    /// so the decision and what is done with the frame are based on the same reading.
    func isPlacementAllowed(tracking: TrackingCondition) -> Bool {
        PlacementPolicy.isAllowed(
            tracking: tracking,
            frameState: worldFrameState,
            isSessionRunning: isCameraLive,
            isBlocked: placementBlockMessage != nil
        )
    }

    /// Whether a position may be determined for something that is not stored as the position of
    /// an annotation: samples of the scan alignment check and observations of the HVAC pipeline.
    /// Needs a running session, a held frame, and usable tracking. A placement lock does not
    /// count here (see `PlacementPolicy.isSamplingAllowed`).
    func isSamplingAllowed(tracking: TrackingCondition) -> Bool {
        PlacementPolicy.isSamplingAllowed(tracking: tracking, frameState: worldFrameState, isSessionRunning: isCameraLive)
    }

    /// The newest frame, or nil while the camera delivers none. The last frame stays readable
    /// on a session that was paused or that stopped, but it shows where the iPad was, not
    /// where it is.
    var currentFrameWhileRunning: ARFrame? {
        guard isRunning, let frame = session.currentFrame else { return nil }
        let age = ProcessInfo.processInfo.systemUptime - frame.timestamp
        return CameraLiveness.isLive(newestFrameAgeSeconds: age) ? frame : nil
    }

    /// Marks the room that owns the coordinate frame. Call this before RoomPlan starts the session.
    func beginRoom(_ roomID: UUID) {
        lifeRecorder.scanStarts()
        // The capture of the scan before goes first: releasing it stops the session, and the
        // session is started again right below, by the reset or by RoomPlan.
        heldCapture = nil
        // The camera view too: none is alive while RoomPlan makes its capture view.
        updateCameraView(at: .scanBegins)
        removeFrameMarker()
        startFreshFrameIfNeeded()
        activeRoomID = roomID
        scanGeneration += 1
        scansBegunByRoom[roomID, default: 0] += 1
        // Nothing may be stored as a position while the room is being captured and until its
        // scan has been checked. The alignment gate lifts or replaces this lock afterwards.
        placementBlockMessage = ScanRules.placingOpensAfterScanMessage
        sessionWasRun()
        lastFrameVerification = nil
        lastFrameVerificationOutcome = nil
        lastFrameVerificationRule = nil
        correctionLedger = FrameCorrectionLedger(generation: scanGeneration)
        correctionInForce = false
        isLiningUpByCorners = false
        recentWorldMapping = []
        endComeBack()
        originChangedAtFrameTime = nil
        verificationRequest = nil
        hasPassedPositionCheck = false
        passedChecksSinceTheScan = PassedChecksSinceTheScan()
        markerIsDueSince = nil
        isVerifyingFrame = false
        beginVisit(keptWorldMap: nil)
        // RoomPlan starts the session itself, right after this call.
        isRunning = true
        isCapturing = true
        // Field, build 107 on iPadOS 27.2.1: RoomPlan never started while the recorder held the delegate place. From
        // here until the capture ends the place is RoomPlan's alone (`SessionListening.action(for:roomPlanCaptures:)`).
        lifeRecorder.listen(to: session, roomPlanCaptures: true)
        handle(.roomBegan)
        AppLog.record("ar", "beginRoom room=\(roomID.uuidString) generation=\(scanGeneration) \(sessionDescription)")
        AppLog.ar.info("AR session now holds the coordinate frame of room \(roomID.uuidString, privacy: .public)")
        startMonitoring()
    }

    // MARK: - Coming back to a room (task 53)

    /// Starts the session from the map that was saved with the scan of `roomID`, so that ARKit
    /// can find the room again (`ARWorldTrackingConfiguration.initialWorldMap`, run with
    /// `.resetTracking` and `.removeExistingAnchors` as Apple's sample does). The configuration
    /// is the annotation configuration otherwise.
    ///
    /// The session then holds the room, but nothing about its frame is known: the state is
    /// `notEstablished` until ARKit reports normal tracking and the marker of the map is back
    /// (`watchComeBack`). Then the origin is put onto the marker, and the position check
    /// decides, as after an interruption. Nothing can be placed before.
    ///
    /// Task 110: `again` is Find the Room after Line Up by Corners, on the same screen and the same visit: the camera
    /// view that shows stays, and the visit keeps its measures and its first start.
    func beginComeBack(_ roomID: UUID, map: ARWorldMap, record: WorldMapRecord? = nil, again: Bool = false) {
        guard ARWorldTrackingConfiguration.isSupported else { return }
        let isAgain = again && comeBackRoomID == roomID && activeRoomID == roomID
        let keptMeasures = comeBackMeasures
        let keptFirstStart = comeBackFirstStartedAt
        lastLookOfInactiveMomentWatch()
        AppLog.record("ar", "come back: start from the saved map room=\(roomID.uuidString) anchors=\(map.anchors.count) "
            + "marker=\(map.anchors.contains { $0.name == Self.markerName }) again=\(isAgain) \(sessionDescription)")
        heldCapture = nil
        // A new frame for the room: a view kept for another room goes. Not when the same screen starts again.
        if !isAgain {
            updateCameraView(at: .scanBegins)
        }
        removeFrameMarker()
        activeRoomID = roomID
        scanGeneration += 1
        handle(.roomEnded)
        placementBlockMessage = RoomFindingTexts.lookAround
        lastFrameVerification = nil
        lastFrameVerificationOutcome = nil
        lastFrameVerificationRule = nil
        lastMarkerDeviation = nil
        correctionLedger = FrameCorrectionLedger(generation: scanGeneration)
        correctionInForce = false
        isLiningUpByCorners = false
        recentWorldMapping = []
        originChangedAtFrameTime = nil
        verificationRequest = nil
        hasPassedPositionCheck = false
        passedChecksSinceTheScan = PassedChecksSinceTheScan()
        markerIsDueSince = nil
        isVerifyingFrame = false
        isCapturing = false
        endComeBack()
        beginVisit(keptWorldMap: record)
        comeBackRoomID = roomID
        comeBackStartedAt = ProcessInfo.processInfo.systemUptime
        comeBackFirstStartedAt = isAgain ? (keptFirstStart ?? comeBackStartedAt) : comeBackStartedAt
        comeBackMeasures = isAgain ? keptMeasures : ComeBackMeasures()

        // Task 64: only this run carries the map. A new scan runs without it.
        let configuration = Self.configuration(for: .comeBack, continuing: session.configuration)
        (configuration as? ARWorldTrackingConfiguration)?.initialWorldMap = map
        session.run(configuration, options: Self.runOptions(for: .comeBack))
        isRunning = true
        hasRunBefore = true
        sessionWasRun()
        startMonitoring()
    }

    // MARK: - Task 110: lining the room up by two corners

    /// The person tapped Line Up by Corners while the saved map hadn't found `roomID`. The second deliberate reset,
    /// next to the come back (docs/AR-SESSION-RULES.md, "Lining the room up by two corners"): a new annotation
    /// configuration WITHOUT the map, `.resetTracking` and `.removeExistingAnchors`, never a pause. While ARKit looks
    /// for the room in its map, tracking stays "relocalizing" and nothing can be measured; without the map it is
    /// normal within about a second. The visit stays a come back (`comeBackRoomID`), so the map is never saved and
    /// positions say `placedAfterRelocalization`. Nothing can be placed until the corners set the origin
    /// (`lineUpByCorners(_:roomID:)`), the marker is set on it, and the position check passes.
    func beginLineUpByCorners(_ roomID: UUID) -> Bool {
        guard ARWorldTrackingConfiguration.isSupported, comeBackRoomID == roomID, activeRoomID == roomID else { return false }
        AppLog.record("ar", "corner line up: the camera starts afresh without the saved map, the person tapped Line Up by Corners "
            + "room=\(roomID.uuidString) intent=\(SessionConfigurationIntent.lineUpByCorners.rawValue) \(sessionDescription)")
        removeFrameMarker()
        scanGeneration += 1
        handle(.roomEnded)
        placementBlockMessage = RoomFindingTexts.lookAround
        lastFrameVerification = nil
        lastFrameVerificationOutcome = nil
        lastFrameVerificationRule = nil
        lastMarkerDeviation = nil
        correctionLedger = FrameCorrectionLedger(generation: scanGeneration)
        correctionInForce = false
        recentWorldMapping = []
        originChangedAtFrameTime = nil
        verificationRequest = nil
        hasPassedPositionCheck = false
        passedChecksSinceTheScan = PassedChecksSinceTheScan()
        markerIsDueSince = nil
        isVerifyingFrame = false
        positionCheckSequenceRuns = false
        settling = PoseSettling()
        if trueFloorShiftMeters != 0 { trueFloorShiftMeters = 0 }
        floorReadings = FloorReadings()
        frameAlignment = nil
        asksForTheOtherWallThisVisit = 0
        comeBackMatchSettling = RoomMatchSettling()
        comeBackStartedAt = ProcessInfo.processInfo.systemUptime
        comeBackFoundAfterSeconds = nil
        cornersSetTheRoomSinceComeBackSeconds = nil
        comeBackMarkerSeen = false
        comeBackLastTracking = nil
        comeBackTrackingStates = []
        isLiningUpByCorners = true
        let configuration = Self.configuration(for: .lineUpByCorners, continuing: session.configuration)
        session.run(configuration, options: Self.runOptions(for: .lineUpByCorners))
        isRunning = true
        hasRunBefore = true
        sessionWasRun()
        startMonitoring()
        return true
    }

    /// The corners lined the room up: the origin goes where `correction` says (the same `setWorldOrigin` path as the
    /// marker logic, `WorldOriginChange`), and the marker is set on it from a camera frame after the change
    /// (`setMarkerAnewIfDue`). Then `watchComeBack` finds the marker with tracking normal, and it is a come back
    /// whose room was found: the origin onto the marker, 15 stable readings, `unverified`, the position check.
    func lineUpByCorners(_ correction: FrameCorrection, roomID: UUID) -> Bool {
        guard isLiningUpByCorners, activeRoomID == roomID, isCameraLive, trackingCondition == .normal,
              let checked = WorldOriginChange.checked(WorldOriginChange.applying(correction)), let frame = currentFrameWhileRunning else {
            AppLog.record("ar", "corner line up: origin not moved, the session is not in a state for it \(sessionDescription)")
            return false
        }
        removeFrameMarker()
        session.setWorldOrigin(relativeTransform: checked)
        originChangedAtFrameTime = frame.timestamp
        markerIsDueSince = ProcessInfo.processInfo.systemUptime
        jumpDetector.appChangedTheFrame(atFrameTime: frame.timestamp, by: .movingTheOrigin)
        cameraJumpedSinceLastReading = false
        AppLog.record("ar", "corner line up: origin moved by the corners, turn=\(String(format: "%.1f", correction.yawDegrees)) degrees \(sessionDescription)")
        return true
    }

    func noteCornerUse(_ use: ComeBackMeasures.CornerUse) {
        comeBackMeasures.corners = use
    }

    /// Task 110: what the come back's check decided about putting the frame back, for the measures.
    func comeBackDecided(_ decision: ComeBackCorrection.Decision) {
        comeBackMeasures.decided(decision)
    }

    /// Task 129, review 2: the estimate of the check that passed last, worked out off the main thread after it ended. One
    /// for another scan or another visit's session is dropped.
    func passedCheckWasMeasured(_ estimate: FrameCorrectionEstimateWithTheTurn, inScanGeneration generation: Int) {
        guard generation == scanGeneration else { return }
        passedChecksSinceTheScan.measured(estimate)
    }

    /// Task 127: a position check's estimate at its end, for the recorder only (nothing is moved by it). Review 1,
    /// Minor 3: kept only while the session still holds the room the check ran in, so it never lands in the next room.
    func positionCheckMeasured(_ estimate: FrameCorrectionEstimate, samplesMiddle: SIMD3<Float>?, roomID: UUID) {
        guard activeRoomID == roomID else { return }
        lastPositionCheckMeasured = PositionCheckMeasured(estimate: estimate, samplesMiddle: samplesMiddle,
                                                          number: (lastPositionCheckMeasured?.number ?? 0) + 1)
    }

    /// Task 118 (the flow audit's M2): a check passed; this is how the frame is lined up for what is placed from now on.
    func frameWasLinedUp(_ new: FrameAlignmentRecord) {
        // Review m2: a correction kept earlier in the visit stays the record while it is in force.
        let record = FrameAlignmentRecord.forTheVisit(new, previous: frameAlignment, correctionInForce: correctionInForce)
        frameAlignment = record
        let locale = Locale(identifier: "en_US_POSIX")
        func number(_ value: Double?) -> String { value.map { String(format: "%.3f", locale: locale, $0) } ?? "none" }
        AppLog.record("ar", "frame alignment for what is placed now: correction=\(record.correction.rawValue) shift=\(number(record.shiftMeters)) m "
            + "turn=\(number(record.turnDegrees)) degrees residual=\(number(record.residualMeters)) m "
            + "evidence=\(record.evidence?.rawValue ?? "none") reason=\(record.reason ?? "none")")
    }

    /// Seconds since the session was started from the map, nil without a visit.
    var comeBackSeconds: TimeInterval? {
        comeBackStartedAt.map { ProcessInfo.processInfo.systemUptime - $0 }
    }

    /// True while the session looks for `roomID` in its saved map and has not found it.
    func isFindingRoom(_ roomID: UUID) -> Bool {
        comeBackRoomID == roomID && comeBackFoundAfterSeconds == nil
    }

    /// True when the session of `roomID` was started from its saved map.
    func cameBackFromTheSavedMap(for roomID: UUID) -> Bool {
        comeBackRoomID == roomID && activeRoomID == roomID
    }

    private func endComeBack() {
        isLiningUpByCorners = false
        cornersSetTheRoomSinceComeBackSeconds = nil
        comeBackFirstStartedAt = nil
        comeBackRoomID = nil
        comeBackStartedAt = nil
        comeBackFoundAfterSeconds = nil
        comeBackMarkerSeen = false
        comeBackLastTracking = nil
        comeBackTrackingStates = []
    }

    /// Task 80: what a visit of a room starts with (a scan, a come back) and ends without.
    private func beginVisit(keptWorldMap record: WorldMapRecord?) {
        positionCheckSequenceRuns = false
        settling = PoseSettling()
        if trueFloorShiftMeters != 0 { trueFloorShiftMeters = 0 }
        floorReadings = FloorReadings()
        frameAlignment = nil
        asksForTheOtherWallThisVisit = 0
        keptWorldMap = record
        worldMapWatch?.cancel()
        worldMapWatch = nil
    }

    // MARK: - Task 80: a better map

    /// The mapping status of the last readings, judged by the weakest of them.
    var currentMappingStatus: WorldMappingStatus {
        WorldMappingStatus.worst(of: recentWorldMapping)
    }

    /// The kind of session that runs now: a come back when it was started from the saved map.
    var worldMapSession: WorldMapSessionKind {
        if let room = activeRoomID, cameBackFromTheSavedMap(for: room) { return .comeBack }
        return .scan
    }

    /// What `WorldMapSaveRule` says about a map taken now at `moment`.
    func worldMapDecision(at moment: WorldMapSaveMoment) -> WorldMapSaveDecision {
        WorldMapSaveRule.decision(
            at: moment, session: worldMapSession, frame: worldFrameState,
            kept: keptWorldMap?.mappingStatus, now: currentMappingStatus
        )
    }

    /// True when a map taken now at `moment` would be kept (`WorldMapSaveRule`): the session
    /// holds a room that was found, the camera delivers frames, no capture runs.
    func worldMapWouldBeKept(at moment: WorldMapSaveMoment) -> Bool {
        guard let room = activeRoomID, isCameraLive, !isCapturing, !isFindingRoom(room) else { return false }
        return worldMapDecision(at: moment).saves
    }

    /// One line in the flight recorder: a map was not saved at `moment`, and why. For the moments
    /// that happen once. The watch for a better map looks every second and writes no line.
    func recordWorldMapNotSaved(at moment: WorldMapSaveMoment) {
        AppLog.record("ar", WorldMapSaveRule.skipLine(
            reason: worldMapDecision(at: moment).skipReason ?? .sessionNotReady,
            moment: moment, session: worldMapSession, frame: worldFrameState,
            hasGivenUp: hasGivenUpOnFrame, now: currentMappingStatus, kept: keptWorldMap
        ))
    }

    /// The map of `record` was written to disk.
    func worldMapWasKept(_ record: WorldMapRecord) {
        guard activeRoomID == record.roomID else { return }
        keptWorldMap = record
    }

    /// Keeps the one task that watches for a better map; the one before is cancelled.
    func keepWorldMapWatch(_ task: Task<Void, Never>) {
        worldMapWatch?.cancel()
        worldMapWatch = task
    }

    /// While the session looks for the room: the tracking states on the way, and the moment
    /// ARKit has found it (`RoomFinding.isMatched`). Then the marker of the map becomes the
    /// marker of the session, and the state machine takes it from there.
    private func watchComeBack() {
        guard let roomID = comeBackRoomID, comeBackFoundAfterSeconds == nil, activeRoomID == roomID, isRunning,
              let frame = currentFrameWhileRunning, let seconds = comeBackSeconds else { return }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        if tracking != comeBackLastTracking {
            comeBackLastTracking = tracking
            comeBackTrackingStates.append(tracking)
            AppLog.record("ar", "come back: tracking \(tracking.rawValue) after \(String(format: "%.1f", seconds)) s")
        }
        let marker = frame.anchors.first { $0.name == Self.markerName }
        if marker != nil, !comeBackMarkerSeen {
            comeBackMarkerSeen = true
            AppLog.record("ar", ComeBackRecordLines.markerSeen(byCorners: isLiningUpByCorners, seconds: seconds) + ", tracking \(tracking.rawValue)")
        }
        // Task 118 (the alignment audit's S7): found once ARKit has held the match for a moment without a camera jump.
        let jumped = cameraJumpedSinceTheComeBackLooked
        cameraJumpedSinceTheComeBackLooked = false
        let isMatched = marker != nil && RoomFinding.isMatched(tracking: tracking, markerSeen: true)
        guard comeBackMatchSettling.observe(isMatched: isMatched, cameraJumped: jumped, at: frame.timestamp), let marker else { return }
        comeBackFoundAfterSeconds = seconds
        let sinceTheComeBackBegan = comeBackFirstStartedAt.map { ProcessInfo.processInfo.systemUptime - $0 }
        let byCorners = isLiningUpByCorners
        if byCorners {
            // Task 110: the marker set on the origin that the corners gave.
            isLiningUpByCorners = false
            comeBackMeasures.corners = .linedUp
            cornersSetTheRoomSinceComeBackSeconds = sinceTheComeBackBegan
        } else if let sinceTheComeBackBegan {
            comeBackMeasures.foundAfterSeconds = sinceTheComeBackBegan
        }
        frameMarker = marker
        markerKeeper = FrameMarkerKeeper()
        let deviation = markerKeeper.deviation(markerReads: marker.transform)
        lastMarkerDeviation = deviation
        // Finding the room moves the camera pose into the frame of the map. That is no jump.
        jumpDetector.appChangedTheFrame(atFrameTime: frame.timestamp, by: .runningTheSession)
        cameraJumpedSinceLastReading = false
        handle(.cameBackFromTheSavedMap)
        AppLog.record("ar", ComeBackRecordLines.roomFound(byCorners: byCorners, seconds: seconds, secondsSinceTheComeBackBegan: sinceTheComeBackBegan)
            + ", tracking on the way \(comeBackTrackingStates.map(\.rawValue).joined(separator: ">")), marker off the origin by "
            + "\(deviation.map { String(format: "%.4f m %.3f degrees", $0.positionMeters, $0.yawDegrees) } ?? "unknown") \(sessionDescription)")
    }

    // MARK: - The camera view of the room

    /// The camera view for the annotation screen. The first call for a room makes it, every
    /// later call gives the same view, until the room ends or a new scan begins.
    ///
    /// The view that comes back is empty: no anchors, no gesture recognizers. Whoever shows
    /// it adds his own and removes them when his screen closes, because the view lives on.
    /// Give it back with `cameraViewWasClosed()`.
    func cameraViewForAnnotation() -> ARView {
        let action = RoomCameraView.action(at: .annotationOpens, holdsView: heldCameraView != nil, sessionHoldsARoom: activeRoomID != nil)
        if let line = RoomCameraView.line(for: action, captureViewIsAlive: heldCapture != nil) {
            AppLog.record("ar", "\(line) made=\(cameraViewsMade + (action == .showKept ? 0 : 1)) \(sessionDescription)")
        }
        if action == .showKept, let kept = heldCameraView {
            Self.empty(kept)
            return kept
        }
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RoomPlan and annotations must share one ARSession (spec §7, §144). This must be false
        // BEFORE the session is assigned: otherwise RealityKit runs its own configuration on it,
        // which starts a new world frame, and every position placed afterwards would no longer
        // line up with the scanned room (docs/AR-SESSION-RULES.md rule 3).
        view.automaticallyConfigureSession = false
        view.session = session
        view.renderOptions.insert(.disableMotionBlur)
        view.environment.sceneUnderstanding.options = []
        cameraViewsMade += 1
        heldCameraView = action == .makeAndKeep ? view : nil
        heldCameraViewIsBlack = false
        return view
    }

    private static var ownPictureWayAtLaunch: OwnCameraPicture.Way? {
        #if DEBUG
        OwnCameraPicture.way(arguments: ProcessInfo.processInfo.arguments)
        #else
        OwnCameraPicture.wayOfTheApp
        #endif
    }

    /// True when `view` is the kept view of the room and its picture was found black before.
    func cameraViewIsKnownBlack(_ view: ARView) -> Bool {
        keepsCameraView(view) && heldCameraViewIsBlack
    }

    /// The picture of `view` was found black while the session delivered frames.
    func cameraViewWasFoundBlack(_ view: ARView) {
        if keepsCameraView(view) {
            heldCameraViewIsBlack = true
        }
    }

    /// Attempts that failed since the frame became unverified (`WorldFrameStateMachine`).
    var failedPositionChecks: Int { frameMachine.failedVerifications }

    // MARK: - A camera screen that closes (build 78)

    /// Only `RoomSessionController.beginClosingCameraScreen` calls these two.
    func cameraScreenCloseBegan() {
        cameraScreensClosing += 1
    }

    func cameraScreenCloseEnded() {
        cameraScreensClosing -= 1
    }

    /// Closing takes the map first and ends the session after, while the next screen may already
    /// be opening. Opened in that moment, the next screen found a session that was about to end,
    /// and the camera went away under it. A map that takes longer than the limit isn't waited for.
    func waitForCameraScreenClose() async {
        let started = ProcessInfo.processInfo.systemUptime
        while cameraScreensClosing > 0, ProcessInfo.processInfo.systemUptime - started < 5, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The annotation screen closed. The view stays with the room.
    func cameraViewWasClosed(_ view: ARView) {
        Self.empty(view)
        updateCameraView(at: .annotationCloses)
        AppLog.record("ar", "camera view given back kept=\(heldCameraView === view) \(sessionDescription)")
    }

    /// True when `view` is the one that is kept for the room.
    func keepsCameraView(_ view: ARView) -> Bool {
        heldCameraView === view
    }

    private func updateCameraView(at moment: RoomCameraView.Moment) {
        let action = RoomCameraView.action(at: moment, holdsView: heldCameraView != nil, sessionHoldsARoom: activeRoomID != nil)
        guard action == .release else { return }
        heldCameraView = nil
        heldCameraViewIsBlack = false
        if let line = RoomCameraView.line(for: action, captureViewIsAlive: heldCapture != nil) {
            AppLog.record("ar", line)
        }
    }

    /// What a screen left behind must not show on the next one.
    private static func empty(_ view: ARView) {
        // Task b89, fix round 2: as a new view, whatever a screen switched on (the zones' occlusion).
        view.environment.sceneUnderstanding.options = []
        for anchor in view.scene.anchors.map({ $0 }) {
            view.scene.removeAnchor(anchor)
        }
        for recognizer in view.gestureRecognizers ?? [] {
            view.removeGestureRecognizer(recognizer)
        }
    }

    /// Keeps `capture` alive until the session of the room ends or the next scan begins.
    /// Call it right after `beginRoom`, with the object that owns the RoomCaptureView.
    func holdCapture(_ capture: AnyObject) {
        heldCapture = capture
    }

    /// A new scan defines a new coordinate frame, so this is the one place where the session is
    /// reset on purpose. Without it, a session that ran before keeps trying to find the place of
    /// the previous scan again (tracking state "relocalizing"). Measured on an iPad Pro with
    /// iPadOS 26.5: RoomPlan then reports an empty room, because tracking never becomes normal.
    /// The anchors and the mesh of the previous room are removed too, so they cannot be hit by
    /// raycasts in the new room.
    ///
    /// Task 64: the configuration of a come back carries the saved map of its room as
    /// `initialWorldMap`. Run again for a new scan, it made ARKit look for that room (pull d,
    /// 2026-10-11: five scans in three rooms stayed "relocalizing" with no wall and failed).
    /// A new scan never carries a map (`SessionConfigurationRules`).
    private func startFreshFrameIfNeeded() {
        defer { hasRunBefore = true }
        guard hasRunBefore, ARWorldTrackingConfiguration.isSupported else { return }
        // The configuration the session already has is run again, so RoomPlan finds the session
        // the way it left it. After a reset with a newly created configuration, anchors were no
        // longer carried along by the next configuration change, which the frame marker needs.
        let running = session.configuration
        let hadMap = Self.carriesWorldMap(running)
        session.run(Self.configuration(for: .scan, continuing: running), options: Self.runOptions(for: .scan))
        sessionWasRun()
        lastScanResetDroppedWorldMap = hadMap
        AppLog.record("ar", SessionConfigurationRules.resetLine(intent: .scan, runningConfigurationHadMap: hadMap) + " \(sessionDescription)")
        AppLog.ar.info("AR session reset for a new room scan")
    }

    /// True when `configuration` would make ARKit look for the room of a saved map.
    static func carriesWorldMap(_ configuration: ARConfiguration?) -> Bool {
        (configuration as? ARWorldTrackingConfiguration)?.initialWorldMap != nil
    }

    /// True while the configuration of the session carries a saved map (a come back).
    var runningConfigurationHasWorldMap: Bool {
        Self.carriesWorldMap(session.configuration)
    }

    /// The configuration for a run with `intent`, made from `current` the way
    /// `SessionConfigurationRules.plan(for:)` says. For a come back the caller sets the map.
    static func configuration(for intent: SessionConfigurationIntent, continuing current: ARConfiguration?) -> ARConfiguration {
        let plan = SessionConfigurationRules.plan(for: intent)
        let base: ARConfiguration?
        switch intent {
        case .scan:
            base = plan.continuesTheRunningConfiguration ? current?.copy() as? ARConfiguration : nil
        case .annotate:
            base = annotationConfiguration(continuing: plan.continuesTheRunningConfiguration ? current : nil)
        case .comeBack, .lineUpByCorners:
            base = annotationConfiguration(continuing: plan.continuesTheRunningConfiguration ? current : nil)
        }
        let configuration = base ?? ARWorldTrackingConfiguration()
        if plan.worldMap == .none, let tracking = configuration as? ARWorldTrackingConfiguration, tracking.initialWorldMap != nil {
            tracking.initialWorldMap = nil
        }
        return configuration
    }

    static func runOptions(for intent: SessionConfigurationIntent) -> ARSession.RunOptions {
        let plan = SessionConfigurationRules.plan(for: intent)
        var options: ARSession.RunOptions = []
        if plan.resetsTracking { options.insert(.resetTracking) }
        if plan.removesExistingAnchors { options.insert(.removeExistingAnchors) }
        return options
    }

    /// Remembers the coordinate frame of the scan by placing the marker on the world origin.
    /// Call this when the scan is about to end, before `runAnnotationConfiguration()`.
    func markScanFrame() {
        removeFrameMarker()
        let marker = ARAnchor(name: Self.markerName, transform: matrix_identity_float4x4)
        session.add(anchor: marker)
        frameMarker = marker
        markerKeeper = FrameMarkerKeeper()
        AppLog.record("ar", "markScanFrame \(sessionDescription)")
    }

    /// World tracking with classified scene reconstruction and plane detection, for annotation.
    ///
    /// Returns at once. `worldFrameState` is `restoring` until the frame of the scan is verified,
    /// and `isPlacementAllowed` is false until then. Use `waitForWorldFrame()` to wait for it.
    func runAnnotationConfiguration() {
        guard ARWorldTrackingConfiguration.isSupported else {
            AppLog.ar.notice("World tracking is not supported here. The annotation configuration was not started.")
            return
        }
        lastLookOfInactiveMomentWatch()
        // A session that delivers no frames does not run, whatever the app believes.
        // After a capture the configuration is always run. Measured on an iPad Pro (M4) with
        // iPadOS 26.5: after a second scan in the same launch the session's configuration
        // already looked like the annotation configuration, the run was skipped, and the camera
        // view of the annotation screen stayed black although fresh frames arrived.
        let mustRun = SessionLifetimeRules.mustRunConfiguration(
            isSessionRunning: isCameraLive,
            runsAnnotationConfiguration: Self.isAnnotationConfiguration(session.configuration),
            frameState: worldFrameState,
            captureHasJustEnded: isCapturing
        )
        guard mustRun else {
            // Every run moves the world origin, so a session that already runs this
            // configuration is left alone.
            AppLog.ar.info("The annotation configuration already runs. The session was not run again.")
            AppLog.record("ar", "runAnnotationConfiguration skipped, it already runs \(sessionDescription)")
            startMonitoring()
            return
        }
        let configuration = Self.configuration(for: .annotate, continuing: session.configuration)
        if let frame = currentFrameWhileRunning {
            lastFrameTime = frame.timestamp
        }

        // RoomPlan and annotations must share the same ARSession, and this call must not pass
        // .resetTracking or .removeExistingAnchors. Either option (or starting a new session here)
        // would invalidate the common world coordinate frame, and every annotation placed afterwards
        // would no longer line up with the scanned room geometry.
        //
        // Even so, the world origin does not stay where it was. Measured on an iPad Pro with
        // iPadOS 26.5 after a RoomPlan capture, in seven scans with the iPad standing still:
        // before this call the camera was 2 to 14 mm away from the origin. After it the camera
        // was reported on the origin, and the marker anchor was found away from the origin by
        // that same distance (the two numbers differed by less than 1 mm each time). An origin
        // that was set with setWorldOrigin is discarded by this call too. Tracking continues and
        // anchors stay in their real place. The monitor puts the origin back onto the marker.
        // With an iPad that was carried during the scan (measured on an iPad Pro M4): the
        // origin moves to where the camera is, by 0.3 to 2.3 m, and the marker is found that
        // far from the origin. The monitor put it back within half a second each time. That
        // break in the camera pose is the app's own doing, so the jump detector is told
        // (`sessionWasRun`).
        AppLog.record("ar", "runAnnotationConfiguration before: wasRunning=\(isRunning) afterCapture=\(isCapturing) \(sessionDescription)")
        session.run(configuration)
        isRunning = true
        isCapturing = false
        hasRunBefore = true
        sessionWasRun()
        handle(.configurationChanged(hasMarker: frameMarker != nil))
        startMonitoring()
    }

    /// Lets go of RoomPlan's capture view and runs the annotation configuration once more.
    /// Returns true when the frame of the scan is verified afterwards.
    ///
    /// Why: a camera view that is made while the capture view of the scan is alive draws a
    /// black picture, although the camera delivers a normal image (docs/AR-SESSION-RULES.md).
    /// The wait is the one of the measurement. Letting go did not stop the session there,
    /// because the app had run its own configuration before.
    func releaseCaptureAndRunAnnotationAgain() async -> Bool {
        let room = activeRoomID
        heldCapture = nil
        AppLog.record("ar", "capture let go before annotation \(sessionDescription)")
        try? await Task.sleep(for: .milliseconds(1500))
        // The room may have ended, or another scan may have begun, during the wait.
        guard let room, activeRoomID == room, !isCapturing else { return false }
        session.run(Self.configuration(for: .annotate, continuing: session.configuration))
        isRunning = true
        sessionWasRun()
        handle(.configurationChanged(hasMarker: frameMarker != nil))
        startMonitoring()
        AppLog.record("ar", "annotation configuration run again after the capture was let go \(sessionDescription)")
        return await waitForWorldFrame()
    }

    /// After every run of the session, by the app or by RoomPlan: frames from before say
    /// nothing, and the run moves the world origin, which is no jump of the camera.
    private func sessionWasRun() {
        lifeRecorder.listen(to: session, roomPlanCaptures: isCapturing)
        lastRunTime = ProcessInfo.processInfo.systemUptime
        freshFramesSeenSinceLastRun = false
        cameraStoppedByItself = false
        cameraJumpedSinceLastReading = false
        jumpDetector.appChangedTheFrame(atFrameTime: lastRunTime, by: .runningTheSession)
        nextFullReadingTime = 0
    }

    /// Suspends while the coordinate frame is being put back onto the marker, after
    /// `runAnnotationConfiguration()` or after the app came back to the foreground. Returns
    /// true only when the frame is verified afterwards. It returns false when the frame is lost,
    /// and also when it is `unverified`: then `RoomSessionController.prepareForPlacing` has to
    /// confirm the position against the real room.
    func waitForWorldFrame() async -> Bool {
        while worldFrameState == .restoring, isRunning, !Task.isCancelled {
            try? await Task.sleep(for: ARSessionStatus.restoringInterval)
        }
        return worldFrameState == .held
    }

    /// Builds the annotation configuration from the configuration the session is already running.
    ///
    /// RoomPlan runs the session with its own subclass of ARWorldTrackingConfiguration. Measured on
    /// an iPad Pro with iPadOS 26.5: switching from that to a newly created
    /// ARWorldTrackingConfiguration makes ARKit start tracking again (the tracking state goes back
    /// to "initializing" and the session identifier changes) even with no reset options. Running a
    /// copy of the current configuration with only the needed properties changed keeps tracking
    /// and all anchors. A new configuration is used only when the session has nothing to continue.
    static func annotationConfiguration(continuing current: ARConfiguration?) -> ARWorldTrackingConfiguration {
        let configuration = (current?.copy() as? ARWorldTrackingConfiguration) ?? ARWorldTrackingConfiguration()
        if isLiDARSupported {
            configuration.sceneReconstruction = .meshWithClassification
        }
        configuration.planeDetection = [.horizontal, .vertical]
        // The checks of the scan and of the position measure with the depth of the camera
        // frames, so the session must deliver it. RoomPlan's configuration has it already.
        if isDepthSupported {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        return configuration
    }

    static var isDepthSupported: Bool {
        ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    static func isAnnotationConfiguration(_ configuration: ARConfiguration?) -> Bool {
        guard let configuration = configuration as? ARWorldTrackingConfiguration else { return false }
        let hasMesh = !isLiDARSupported || configuration.sceneReconstruction == .meshWithClassification
        let hasDepth = !isDepthSupported || configuration.frameSemantics.contains(.sceneDepth)
        return hasMesh && hasDepth && configuration.planeDetection == [.horizontal, .vertical]
    }

    /// Blocks or allows placing for a reason that has nothing to do with tracking, for example a
    /// room model that may not line up with the camera view. Pass nil to allow placing again.
    func setPlacementBlock(message: String?) {
        placementBlockMessage = message
    }

    /// Switches the camera off when no room holds the session. While the session holds the
    /// frame of a room, this does NOTHING: the camera is only switched off together with the
    /// end of the room's session (`endRoom()`), so that the frame is never half gone.
    ///
    /// When the session ends is decided by `SessionLifetimeRules` and applied by
    /// `RoomSessionController.handle`. Task 73: a camera screen that closes reports its event
    /// there (`.scanCompletionClosed`, `.annotationClosed`), and the session ends with the
    /// screen. Measured on the device: once the camera was switched off, ARKit found its place
    /// in the room again only with the map saved by the scan (`beginComeBack`).
    func suspendForScreenClose() {
        guard activeRoomID == nil else {
            AppLog.ar.info("A screen was closed. The AR session of the room stays active.")
            AppLog.record("ar", "screen closed, session kept \(sessionDescription)")
            return
        }
        stopCamera()
    }

    /// Old name of `suspendForScreenClose()`, kept so that callers written before the session
    /// lifetime rules existed keep compiling and do the right thing. It no longer switches the
    /// camera off while a room's session is held. New code calls `suspendForScreenClose()` or
    /// `endRoom()`. It carries no deprecation attribute, because that would put a warning into
    /// code of another task.
    func pause() {
        suspendForScreenClose()
    }

    /// Ends the session of the room: switches the camera off and releases the coordinate frame.
    /// Positions from the next session will be in a different frame, so nothing can be placed
    /// in AR for this room any more until it is scanned again.
    func endRoom() {
        AppLog.record("ar", "endRoom room=\(activeRoomID?.uuidString ?? "none")")
        lifeRecorder.roomEnded()
        stopCamera()
        heldCapture = nil
        // After the camera was switched off: letting the view go stops nothing that runs.
        updateCameraView(at: .roomEnds)
        removeFrameMarker()
        activeRoomID = nil
        lastPositionCheckMeasured = nil
        endComeBack()
        beginVisit(keptWorldMap: nil)
        placementBlockMessage = nil
        isCapturing = false
        isVerifyingFrame = false
        handle(.roomEnded)
    }

    #if DEBUG
    /// For the device self test only (`-selfTestPauseCamera`): switches the camera off while
    /// the session keeps the room, which the app itself never does. It is what the app did
    /// when the annotation screen was closed in the build in which the shifted frame was found.
    func debugSwitchCameraOffKeepingRoom() {
        stopCamera()
    }
    #endif

    private func stopCamera() {
        guard isRunning || monitorTask != nil else { return }
        AppLog.record("ar", "stopCamera: session.pause() \(sessionDescription)")
        session.pause()
        isRunning = false
        cameraStoppedByItself = false
        // The app stopped the frames itself: nothing is left to watch (audit SCAN-3).
        inactiveMomentWatchUntil = nil
        jumpDetector.reset()
        cameraJumpedSinceLastReading = false
        handle(.interrupted)
        stopMonitoring()
        apply(ARSessionStatus.notRunning)
        AppLog.ar.info("AR session paused")
    }

    private func removeFrameMarker() {
        if let frameMarker {
            session.remove(anchor: frameMarker)
        }
        frameMarker = nil
        // Task 114: a new marker, a new visit or a new frame starts with the keeper expecting it on the origin.
        markerKeeper = FrameMarkerKeeper()
    }

    // MARK: - App lifecycle

    /// After a screen lock, an app switch, or Control Center, ARKit may come back with a
    /// different world frame. RoomPlan may own the session delegate, so session interruption
    /// callbacks cannot be relied on. The app's own activity is observed instead, and the frame
    /// is verified again before anything may be placed.
    private func observeAppLifecycle() {
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appChangedActivity(isActive: false) }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appChangedActivity(isActive: true) }
            },
        ]
    }

    private func appChangedActivity(isActive: Bool) {
        isAppActive = isActive
        guard activeRoomID != nil else { return }
        // Where the iPad was before the interruption says nothing about where it is afterwards.
        jumpDetector.reset()
        cameraJumpedSinceLastReading = false
        if isActive {
            // iPadOS starts the camera again by itself. Frames from before do not count.
            lastRunTime = ProcessInfo.processInfo.systemUptime
            freshFramesSeenSinceLastRun = false
        }
        guard !cameraStoppedByItself else {
            // The session had stopped before. It is reported as resumed when frames arrive.
            return
        }
        // Task 83: during a scan, a moment the app is inactive (an edge swipe, a notification) counts only when the
        // camera really stopped meanwhile (`CameraLiveness.inactiveMomentInterrupts`).
        if !isActive, isCapturing {
            // Audit SCAN-3: the moment before is still being watched, so whether the camera ran through it isn't known.
            // Two moments can't be told apart, so that one counts as an interruption now.
            if inactiveMomentWatchUntil != nil {
                inactiveMomentWatchUntil = nil
                AppLog.record("ar", "app became inactive again while the moment before was watched, counted as an interruption \(sessionDescription)")
                handle(.interrupted)
                handle(.resumed)
            }
            inactiveDuringCapture = true
            framesKeptComingWhileInactive = false
            inactiveSince = ProcessInfo.processInfo.systemUptime
            AppLog.record("ar", "app became inactive during the scan, judged when it comes back \(sessionDescription)")
            return
        }
        if isActive, inactiveDuringCapture {
            inactiveDuringCapture = false
            // Task 91: a moment shorter than the poll's step had no poll inside it, so the newest frame is read once
            // more. Audit SCAN-3 (task 100): a frame read only now may be from a camera that stopped late in the
            // moment, and a moment under 0.2 s can't show a frame from after the margin at all. So a frame from after
            // the margin, or one as young as a running camera's, starts a watch of the frames for a second
            // (`CameraLiveness.verdictWhenActiveAgain`), and the monitor decides (`watchAfterInactiveMoment`).
            let now = ProcessInfo.processInfo.systemUptime
            let verdict: CameraLiveness.InactiveMomentVerdict = isCapturing
                ? CameraLiveness.verdictWhenActiveAgain(
                    framesSeenWhileInactive: framesKeptComingWhileInactive, newestFrameTimestamp: session.currentFrame?.timestamp,
                    inactiveSince: inactiveSince, now: now
                )
                : .interrupted
            switch verdict {
            case .keptRunning:
                AppLog.record("ar", "app became active, the camera kept running during the scan, nothing to restore \(sessionDescription)")
            case .interrupted:
                AppLog.record("ar", "app became active, the camera stopped while it was inactive during the scan \(sessionDescription)")
                handle(.interrupted)
                handle(.resumed)
            case .watchUntil(let until):
                inactiveMomentWatchUntil = until
                inactiveMomentLastLook = now
                AppLog.record("ar", String(format: "app became active after %.2f s, a young frame, the frames are watched for a moment ", now - inactiveSince)
                    + sessionDescription)
                // Review of task 100, item 1 (must): the monitor sleeps up to 0.5 s between passes during a capture, and
                // a first look that late could see a restarted camera's fresh frames. Its next pass is now, and every
                // pass of the watch follows 15 ms later (`monitorOnce`), so a stall shows before a restart could.
                if monitorTask != nil {
                    stopMonitoring()
                    startMonitoring()
                }
            }
            return
        }
        handle(isActive ? .resumed : .interrupted)
        AppLog.record("ar", "app became \(isActive ? "active" : "inactive") \(sessionDescription)")
        AppLog.ar.info("App became \(isActive ? "active" : "inactive", privacy: .public), world frame is \(self.worldFrameState.rawValue, privacy: .public)")
    }

    // MARK: - Monitoring

    // RoomPlan may install itself as the ARSession delegate while it captures, so delegate
    // callbacks cannot be relied on during a scan. The status and the frame marker are read
    // from the newest frame on a timer instead (design decision D3).
    private func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.monitorOnce() else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
    }

    /// Returns how long to wait until the next pass.
    ///
    /// After a scan, every pass reads the camera pose, so that every frame is compared with
    /// the frame before it (`CameraJumpDetector`). Everything else is read ten times a second,
    /// and on every pass while the frame is being put back.
    private func monitorOnce() -> Duration {
        let now = ProcessInfo.processInfo.systemUptime
        if let until = inactiveMomentWatchUntil {
            watchAfterInactiveMoment(until: until)
        }
        let watchesEveryFrame = activeRoomID != nil && !isCapturing && isRunning
        if watchesEveryFrame {
            watchCameraPose()
        }
        observeFrameGeneration()
        // Audit SCAN-3: during a capture there is no marker until Finish, so a frame that is restoring can't move on;
        // reading it every 15 ms on the main thread did nothing but cost.
        let restoringNeedsReading = worldFrameState == .restoring && !isCapturing
        if now >= nextFullReadingTime || restoringNeedsReading {
            // RoomPlan may have taken the delegate since the last reading (review A, M1). Not during its capture.
            lifeRecorder.listen(to: session, roomPlanCaptures: isCapturing)
            watchCameraLiveness()
            let status = ARSessionStatus.read(frame: currentFrameWhileRunning)
            apply(status)
            watchTracking(status.trackingCondition)
            watchComeBack()
            setMarkerAnewIfDue()
            takeBackOwedCorrectionIfPossible()
            checkWorldFrame()
            nextFullReadingTime = now + (watchesEveryFrame ? ARSessionStatus.trackingWatchSeconds : ARSessionStatus.pollingSeconds)
        }
        // Audit SCAN-3: the watch after an inactive moment reads the newest frame on every pass, so a stall shows
        // before a camera that stopped could deliver a new frame.
        let readsOften = watchesEveryFrame || restoringNeedsReading || inactiveMomentWatchUntil != nil
        return readsOften ? ARSessionStatus.restoringInterval : ARSessionStatus.pollingInterval
    }

    /// Review 2 of task 100, finding B: the capture ends at Finish, or when RoomPlan ends it by itself, not when the
    /// annotation configuration runs seconds later. The scan flow calls this there, before RoomPlan stops: a stop, or
    /// the processing screen holding the main thread, would otherwise read as a stall or a gap.
    func endInactiveMomentWatch() {
        lastLookOfInactiveMomentWatch()
    }

    /// Review of task 100, item 3: where a capture ends, a watch still going gets its last look and ends. The scan flow
    /// calls it at Finish (`endInactiveMomentWatch`); running the annotation configuration and a come back call it too,
    /// for the self test and the iPad drive.
    private func lastLookOfInactiveMomentWatch() {
        guard let until = inactiveMomentWatchUntil else { return }
        watchAfterInactiveMoment(until: until, endsNow: true)
        inactiveMomentWatchUntil = nil
    }

    /// Audit SCAN-3 (task 100): one read of the watch after a moment the app was inactive during a scan. A newest frame
    /// that grows old means the camera stopped in that moment, and it counts as an interruption, late; frames that
    /// keep coming until the end of the watch mean it kept running.
    ///
    /// Review of task 100, item 3: the watch ends where the capture ends. `endsNow` is that last look, made before the
    /// app runs the session (a run leaves no new frame for about 0.42 s, which would read as a stall): a stall or a gap
    /// counts as before, otherwise the camera kept running.
    private func watchAfterInactiveMoment(until: TimeInterval, endsNow: Bool = false) {
        // A new inactive moment decides this one (`appChangedActivity`).
        guard isAppActive else { return }
        guard isCapturing else {
            inactiveMomentWatchUntil = nil
            AppLog.record("ar", "the capture ended during the watch after an inactive moment, the watch ends \(sessionDescription)")
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // Review of task 100, item 2: a look later than 0.17 s after the one before (the main thread was held up) can't
        // vouch for the gap, and the moment counts as an interruption (`CameraLiveness.largestGapBetweenLooksSeconds`).
        let previousLook = inactiveMomentLastLook
        inactiveMomentLastLook = now
        let newest = session.currentFrame?.timestamp
        guard let verdict = CameraLiveness.verdictWhileWatching(
            newestFrameTimestamp: newest, now: now, until: endsNow ? now : until, previousLook: previousLook
        ) else {
            return
        }
        inactiveMomentWatchUntil = nil
        // Review 2 of task 100, minor 1: which rule fired, with its numbers, so the recording tells a held-up main
        // thread from a camera that really stopped.
        let gap = now - previousLook
        let age = newest.map { String(format: "%.2f s", now - $0) } ?? "none"
        let look = endsNow ? "at the end of the capture" : "after the app became active"
        if verdict == .interrupted {
            if gap > CameraLiveness.largestGapBetweenLooksSeconds {
                AppLog.record("ar", String(format: "the watch's looks were %.2f s apart %@ (the app was held up), ", gap, look)
                    + "the newest picture \(age) old, the inactive moment counts as an interruption \(sessionDescription)")
            } else {
                AppLog.record("ar", "the frames stopped \(look), the newest picture \(age) old, "
                    + "the inactive moment counts as an interruption \(sessionDescription)")
            }
            handle(.interrupted)
            handle(.resumed)
        } else {
            AppLog.record("ar", "the frames kept coming \(look), the newest picture \(age) old, "
                + "the camera kept running during the scan \(sessionDescription)")
        }
    }

    /// A session that delivers no frames although nobody stopped it was interrupted. The frame
    /// is unverified afterwards. When frames arrive again, the interruption is over.
    private func watchCameraLiveness() {
        guard activeRoomID != nil else { return }
        let age = newestFrameAgeSeconds
        // Task 83: while the app is inactive during a scan, a frame taken after it went inactive means the camera
        // kept running. (A frame from just before would still look live for up to a second.)
        if inactiveDuringCapture, !isAppActive, CameraLiveness.framesKeptComing(
            newestFrameTimestamp: session.currentFrame?.timestamp, inactiveSince: inactiveSince, now: ProcessInfo.processInfo.systemUptime
        ) {
            framesKeptComingWhileInactive = true
        }
        if let frame = session.currentFrame, CameraLiveness.isFresh(frameTimestamp: frame.timestamp, lastRunTime: lastRunTime) {
            freshFramesSeenSinceLastRun = true
        }
        if isRunning {
            let stopped = CameraLiveness.hasStoppedByItself(
                newestFrameAgeSeconds: age,
                freshFramesSeenSinceLastRun: freshFramesSeenSinceLastRun,
                isAppActive: isAppActive,
                secondsSinceLastRun: ProcessInfo.processInfo.systemUptime - lastRunTime
            )
            guard stopped else { return }
            AppLog.record("ar", "FRAMES STALLED, the session stopped by itself \(sessionDescription)")
            AppLog.ar.error("The AR session stopped delivering frames although the app did not stop it")
            isRunning = false
            cameraStoppedByItself = true
            jumpDetector.reset()
            cameraJumpedSinceLastReading = false
            handle(.interrupted)
        } else if cameraStoppedByItself, CameraLiveness.isLive(newestFrameAgeSeconds: age) {
            isRunning = true
            cameraStoppedByItself = false
            AppLog.record("ar", "frames arrive again \(sessionDescription)")
            handle(.resumed)
        }
    }

    /// Compares the camera pose of every new frame with the one of the frame before.
    private func watchCameraPose() {
        guard let frame = currentFrameWhileRunning else { return }
        guard let jump = jumpDetector.observe(pose: frame.camera.transform, frameTime: frame.timestamp) else { return }
        cameraJumpedSinceLastReading = true
        cameraJumpedSinceTheComeBackLooked = true
        settling.disturbed(at: ProcessInfo.processInfo.systemUptime)
        AppLog.record("ar", "camera jump: moved \(jump.movedMeters) m and turned \(jump.turnedDegrees) degrees "
            + "in \(jump.seconds) s between two frames, limit passed: \(jump.exceeded.rawValue) \(sessionDescription)")
    }

    /// Tells the state machine how tracking is. After a loss of tracking the marker cannot
    /// vouch for the frame any more, and the frame becomes unverified.
    private func watchTracking(_ reported: TrackingCondition) {
        guard isRunning, activeRoomID != nil else { return }
        settling.trackingObserved(reported, at: ProcessInfo.processInfo.systemUptime)
        handle(.trackingObserved(reported))
    }

    /// Reads the marker from the newest frame and lets the state machine decide.
    /// The frame is used only inside this function.
    private func checkWorldFrame() {
        guard isRunning, activeRoomID != nil, let frameMarker else { return }
        guard let frame = currentFrameWhileRunning, frame.timestamp > lastFrameTime else {
            handle(.timePassed)
            return
        }
        lastFrameTime = frame.timestamp
        // Review must-fix 1 of task 114 and the second review's minor 5: one package decision skips a frame with
        // tracking that doesn't allow reading anchors, and one from right after the app's own move of the origin (it may
        // still show the marker in the numbers of before; the keeper would make the move a second time).
        guard FrameMarkerKeeper.look(
            frameTime: frame.timestamp, originMovedAtFrameTime: originChangedAtFrameTime,
            trackingAllowsReading: ARSessionStatus.condition(of: frame.camera.trackingState).allowsReadingAnchors
        ) == .read else {
            handle(.timePassed)
            return
        }
        // Task 114: judged against where the keeper expects the marker (on the origin, or where a correction put it).
        guard let marker = frame.anchors.first(where: { $0.identifier == frameMarker.identifier }),
              let deviation = markerKeeper.deviation(markerReads: marker.transform) else {
            handle(.markerMissing)
            return
        }
        let cameraJumped = cameraJumpedSinceLastReading
        cameraJumpedSinceLastReading = false
        lastMarkerDeviation = deviation

        let stateBefore = worldFrameState
        let action = handle(.markerRead(deviation: deviation, cameraJumped: cameraJumped))
        #if DEBUG
        onMarkerReading?(deviation, stateBefore, action)
        #endif
        if action == .correctOrigin {
            // Review minor 3: whether ARKit went back to its saved map or the map moved, while a correction is in force.
            if let line = markerKeeper.putBackRecordLine(markerReads: marker.transform) {
                AppLog.record("ar", line)
            }
            session.setWorldOrigin(relativeTransform: markerKeeper.putBack(markerReads: marker.transform))
            originChangedAtFrameTime = frame.timestamp
            // Task 80: a correction above the quiet limits starts the settle wait again.
            settling.originCorrected(by: deviation, at: ProcessInfo.processInfo.systemUptime)
            if PoseSettling.isAboveQuietLimits(deviation) {
                originMovesAboveTheQuietLimits += 1
                // Review m1 of task 108: the check now passes after 2 s of steadiness (3.5 s before), so a correction
                // can come after the pass; the iPad visit shows how often.
                if let seconds = positionCheckPass.secondsSinceThePass(at: ProcessInfo.processInfo.systemUptime) {
                    AppLog.record("ar", "origin put back \(String(format: "%.1f", seconds)) s after the pass by \(deviation.positionMeters) m")
                }
            }
            // The move of the origin shows as a break in the camera pose. It is no jump.
            jumpDetector.appChangedTheFrame(atFrameTime: frame.timestamp, by: .movingTheOrigin)
            cameraJumpedSinceLastReading = false
            AppLog.record("ar", "world origin put back: was \(deviation.positionMeters) m and \(deviation.yawDegrees) degrees off")
            AppLog.ar.info("World origin was \(deviation.positionMeters, privacy: .public) m and \(deviation.yawDegrees, privacy: .public) degrees off the scan frame, put back")
        }
    }

    // MARK: - Flight recorder

    /// Seconds since the newest frame was captured, nil when the session has no frame.
    /// ARFrame timestamps and `systemUptime` count the same clock.
    var newestFrameAgeSeconds: TimeInterval? {
        session.currentFrame.map { ProcessInfo.processInfo.systemUptime - $0.timestamp }
    }

    /// What the session looks like right now, for the flight recorder.
    var sessionDescription: String {
        let age = newestFrameAgeSeconds.map { String(format: "%.2f", $0) } ?? "none"
        let tracking = session.currentFrame.map { String(describing: ARSessionStatus.condition(of: $0.camera.trackingState)) } ?? "noFrame"
        let delegate = session.delegate.map { String(describing: type(of: $0)) } ?? "none"
        let configuration = session.configuration.map { String(describing: type(of: $0)) } ?? "none"
        // How bright the room was (about 1000 in a lit room) and how many points the camera found, so a
        // dark room or a blank wall can be told apart from a fault.
        let light = session.currentFrame?.lightEstimate.map { String(format: "%.0f", $0.ambientIntensity) } ?? "none"
        let points = session.currentFrame?.rawFeaturePoints.map { String($0.points.count) } ?? "none"
        return "[isRunning=\(isRunning) frameAge=\(age)s tracking=\(tracking) frame=\(worldFrameState.rawValue) "
            + "block=\(placementBlockMessage != nil) delegate=\(delegate) configuration=\(configuration) "
            + "light=\(light) points=\(points)]"
    }

    @discardableResult
    private func handle(_ event: WorldFrameEvent) -> WorldFrameAction {
        let now = ProcessInfo.processInfo.systemUptime
        let disturbancesBefore = frameMachine.disturbances
        let action = frameMachine.handle(event, at: now)
        // Task 80: whatever moved the frame starts the settle wait again. A reading of the
        // marker is judged by its deviation where the origin is put back (`checkWorldFrame`),
        // and tracking by its condition (`watchTracking`).
        switch event {
        case .markerRead, .trackingObserved:
            break
        case .roomBegan, .roomEnded, .configurationChanged, .interrupted, .resumed, .markerMissing, .timePassed,
             .physicalVerification, .positionCheckRequired, .framePutBack, .cameBackFromTheSavedMap:
            if frameMachine.disturbances != disturbancesBefore {
                settling.disturbed(at: now)
            }
        }
        if worldFrameState != frameMachine.state {
            AppLog.ar.info("World frame: \(self.worldFrameState.rawValue, privacy: .public) to \(self.frameMachine.state.rawValue, privacy: .public)")
            AppLog.record("ar", "world frame \(worldFrameState.rawValue) to \(frameMachine.state.rawValue) on \(String(describing: event).prefix(260))")
            worldFrameState = frameMachine.state
            // Second review of task 108, m-new-5: a correction after the position is no longer confirmed is not
            // "after the pass".
            positionCheckPass.frameStateChanged(to: worldFrameState)
        }
        observeFrameGeneration()
        if hasGivenUpOnFrame != frameMachine.hasGivenUp {
            hasGivenUpOnFrame = frameMachine.hasGivenUp
            AppLog.record("ar", hasGivenUpOnFrame
                ? "placing in AR ended for this room after \(frameMachine.failedVerifications) failed position checks"
                : "placing in AR is possible again")
        }
        return action
    }

    /// Assigns only what changed, because every assignment to an observed property redraws the views that read it.
    private func apply(_ status: ARSessionStatus) {
        if trackingQuality != status.trackingQuality { trackingQuality = status.trackingQuality }
        // Said only when it stands in the way of what the user is doing: during a scan, or
        // when placing is refused for it.
        let message = positionSensingWatch.observe(
            status.trackingCondition,
            at: ProcessInfo.processInfo.systemUptime,
            blocksTheUser: PositionSensingAdvice.blocksTheUser(status.trackingCondition, isScanning: isCapturing)
        )
        if trackingMessage != message {
            trackingMessage = message
            AppLog.record("ar", "message on screen: \(message ?? "none") [condition=\(status.trackingCondition)]")
        }
        if meshAnchorCount != status.meshAnchorCount { meshAnchorCount = status.meshAnchorCount }
        if worldMappingStatusDescription != status.worldMappingDescription {
            worldMappingStatusDescription = status.worldMappingDescription
        }
        if let mapping = status.worldMapping {
            recentWorldMapping = Array((recentWorldMapping + [mapping]).suffix(Self.recentWorldMappingReadings))
        }
    }
}
