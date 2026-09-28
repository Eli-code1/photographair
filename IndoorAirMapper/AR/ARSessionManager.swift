import ARKit
import IndoorAirMapperCore
import Observation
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

    /// Room whose coordinate frame the session currently holds.
    private(set) var activeRoomID: UUID?
    /// Goes up by one every time a room scan begins. Code that waits can tell with it whether
    /// the session still belongs to the scan it started with, also when the room is the same.
    @ObservationIgnored private(set) var scanGeneration = 0
    private(set) var worldFrameState: WorldFrameState = .notEstablished
    /// True when the position of the iPad in the room could not be confirmed in several
    /// attempts. Placing in AR is over for this room then. Only a new scan starts afresh.
    private(set) var hasGivenUpOnFrame = false
    /// True while an attempt to confirm the position runs (`ScanAlignmentGate.verifyFrame`).
    private(set) var isVerifyingFrame = false
    /// What the last attempt to confirm the position found, for diagnostics.
    @ObservationIgnored private(set) var lastFrameVerification: ScanAlignmentResult?
    /// Set while placing is not allowed for a reason other than tracking, with the text for the user.
    private(set) var placementBlockMessage: String?
    private(set) var trackingQuality: TrackingQuality = .unknown
    /// Spec §137 text while tracking is reduced, nil while tracking is normal or not started.
    private(set) var trackingMessage: String?
    private(set) var meshAnchorCount = 0
    private(set) var worldMappingStatusDescription = ARSessionStatus.noFrameDescription

    /// False while the camera is off. The last frame stays readable then, but it is old.
    @ObservationIgnored private var isRunning = false
    /// True from the start of a room scan until the configuration is changed at its end.
    @ObservationIgnored private var isCapturing = false
    /// When the camera last delivered a frame that was new, to notice a camera that delivers none.
    @ObservationIgnored private var newestFrame: (timestamp: TimeInterval, seenAt: TimeInterval)?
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
    /// True while the newest frame is older than `FrameLiveness.stalledAfterSeconds` although
    /// the camera should be on. Kept so a stall is recorded once, not on every reading.
    @ObservationIgnored private var framesAreStalled = false

    // World frame monitoring. The decisions are made by `WorldFrameStateMachine` in the package.
    @ObservationIgnored private var frameMachine = WorldFrameStateMachine()
    /// An anchor placed on the world origin of the scan. ARKit keeps it in its real place, so
    /// its transform shows where the origin of the scan is in the current frame.
    @ObservationIgnored private var frameMarker: ARAnchor?
    @ObservationIgnored private var lastFrameTime: TimeInterval = 0
    /// The last camera pose that was known to be in the frame of the scan.
    @ObservationIgnored private var cameraReference: (time: TimeInterval, pose: simd_float4x4)?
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
        observeAppLifecycle()
    }

    var currentFrame: ARFrame? {
        session.currentFrame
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
            isSessionRunning: isRunning,
            sessionHoldsThisRoom: activeRoomID != nil
        )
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
        return frame.camera.transform
    }

    /// What to tell the user about the coordinate frame, nil when there is nothing to tell.
    var frameMessage: String? {
        guard activeRoomID != nil else { return nil }
        if isVerifyingFrame {
            return WorldFrameTexts.verifyingMessage
        }
        return WorldFrameTexts.message(for: worldFrameState, hasGivenUp: hasGivenUpOnFrame)
    }

    /// Whether "Try Again" (`RoomSessionController.prepareForPlacing`) can help.
    var offersTryAgainForFrame: Bool {
        guard activeRoomID != nil, !isVerifyingFrame else { return false }
        return WorldFrameTexts.offersTryAgain(for: worldFrameState, hasGivenUp: hasGivenUpOnFrame)
    }

    /// Whether a position may be determined for the check of the frame itself. Such samples
    /// are compared with the saved room model and thrown away.
    func isVerificationSamplingAllowed(tracking: TrackingCondition) -> Bool {
        PlacementPolicy.isVerificationSamplingAllowed(tracking: tracking, frameState: worldFrameState, isSessionRunning: isRunning)
    }

    /// Only `ScanAlignmentGate.verifyFrame` calls these two.
    func frameVerificationBegan() {
        isVerifyingFrame = true
    }

    /// `passed` is nil when the attempt was broken off and does not count.
    func frameVerificationEnded(passed: Bool?, result: ScanAlignmentResult?) {
        isVerifyingFrame = false
        lastFrameVerification = result
        if let passed {
            handle(.physicalVerification(passed: passed))
        }
    }

    // MARK: - Tracking

    /// Tracking as the newest frame reports it, with the reason when it is limited.
    var trackingCondition: TrackingCondition {
        isRunning ? ARSessionStatus.read(from: session).trackingCondition : .noFrame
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
            isSessionRunning: isRunning,
            isBlocked: placementBlockMessage != nil
        )
    }

    /// Whether a position may be determined for something that is not stored as the position of
    /// an annotation: samples of the scan alignment check and observations of the HVAC pipeline.
    /// Needs a running session, a held frame, and usable tracking. A placement lock does not
    /// count here (see `PlacementPolicy.isSamplingAllowed`).
    func isSamplingAllowed(tracking: TrackingCondition) -> Bool {
        PlacementPolicy.isSamplingAllowed(tracking: tracking, frameState: worldFrameState, isSessionRunning: isRunning)
    }

    /// The newest frame, or nil while the camera is off. The last frame stays readable on a
    /// paused session, but it shows where the iPad was, not where it is.
    var currentFrameWhileRunning: ARFrame? {
        isRunning ? session.currentFrame : nil
    }

    /// Marks the room that owns the coordinate frame. Call this before RoomPlan starts the session.
    func beginRoom(_ roomID: UUID) {
        // The capture of the scan before goes first: releasing it stops the session, and the
        // session is started again right below, by the reset or by RoomPlan.
        heldCapture = nil
        removeFrameMarker()
        startFreshFrameIfNeeded()
        activeRoomID = roomID
        scanGeneration += 1
        // Nothing may be stored as a position while the room is being captured and until its
        // scan has been checked. The alignment gate lifts or replaces this lock afterwards.
        placementBlockMessage = ScanRules.placingOpensAfterScanMessage
        cameraReference = nil
        newestFrame = nil
        lastFrameVerification = nil
        isVerifyingFrame = false
        // RoomPlan starts the session itself, right after this call.
        isRunning = true
        isCapturing = true
        handle(.roomBegan)
        AppLog.record("ar", "beginRoom room=\(roomID.uuidString) generation=\(scanGeneration) \(sessionDescription)")
        AppLog.ar.info("AR session now holds the coordinate frame of room \(roomID.uuidString, privacy: .public)")
        startMonitoring()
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
    private func startFreshFrameIfNeeded() {
        defer { hasRunBefore = true }
        guard hasRunBefore, ARWorldTrackingConfiguration.isSupported else { return }
        // The configuration the session already has is run again, so RoomPlan finds the session
        // the way it left it. After a reset with a newly created configuration, anchors were no
        // longer carried along by the next configuration change, which the frame marker needs.
        session.run(session.configuration ?? ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        AppLog.record("ar", "session reset for a new scan")
        AppLog.ar.info("AR session reset for a new room scan")
    }

    /// Remembers the coordinate frame of the scan by placing the marker on the world origin.
    /// Call this when the scan is about to end, before `runAnnotationConfiguration()`.
    func markScanFrame() {
        removeFrameMarker()
        let marker = ARAnchor(name: Self.markerName, transform: matrix_identity_float4x4)
        session.add(anchor: marker)
        frameMarker = marker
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
        // After a capture the configuration is ALWAYS run. Measured on an iPad Pro (M4) with
        // iPadOS 26.5: after a second scan in the same launch the session's configuration
        // already looked like the annotation configuration, the run was skipped, and the camera
        // view of the annotation screen stayed black (brightness 0.000) although fresh frames
        // with normal tracking arrived.
        let mustRun = isCapturing || SessionLifetimeRules.mustRunConfiguration(
            isSessionRunning: isRunning,
            runsAnnotationConfiguration: Self.isAnnotationConfiguration(session.configuration),
            frameState: worldFrameState
        )
        guard mustRun else {
            // Every run moves the world origin, so a session that already runs this
            // configuration is left alone.
            AppLog.ar.info("The annotation configuration already runs. The session was not run again.")
            AppLog.record("ar", "runAnnotationConfiguration skipped, already running \(sessionDescription)")
            startMonitoring()
            return
        }
        let configuration = Self.annotationConfiguration(continuing: session.configuration)
        // The run below moves the world origin to where the camera is (measured with a carried
        // iPad: 0.3 to 2.3 m). That break in the camera pose is the app's own doing and says
        // nothing about the frame, so no pose from before the run may be compared with a pose
        // after it. Measured: with the reference kept, every scan made while walking ended as
        // "camera jumped", the frame became unverified, and the owner had to scan again.
        cameraReference = nil
        if isRunning, let frame = session.currentFrame {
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
        // Not yet measured: the same with an iPad that was carried during the scan.
        AppLog.record("ar", "runAnnotationConfiguration before: wasRunning=\(isRunning) afterCapture=\(isCapturing) \(sessionDescription)")
        session.run(configuration)
        isRunning = true
        isCapturing = false
        hasRunBefore = true
        newestFrame = nil
        framesAreStalled = false
        handle(.configurationChanged(hasMarker: frameMarker != nil))
        startMonitoring()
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
        return configuration
    }

    static func isAnnotationConfiguration(_ configuration: ARConfiguration?) -> Bool {
        guard let configuration = configuration as? ARWorldTrackingConfiguration else { return false }
        let hasMesh = !isLiDARSupported || configuration.sceneReconstruction == .meshWithClassification
        return hasMesh && configuration.planeDetection == [.horizontal, .vertical]
    }

    /// Blocks or allows placing for a reason that has nothing to do with tracking, for example a
    /// room model that may not line up with the camera view. Pass nil to allow placing again.
    func setPlacementBlock(message: String?) {
        placementBlockMessage = message
    }

    /// Call when a screen that used the camera is closed. While the session holds the frame of
    /// a room, this does NOTHING: the camera stays on.
    ///
    /// Why: measured on the device, once the camera was switched off ARKit did not find its
    /// place in the room again (tracking stayed in "relocalizing" for 30 seconds in three
    /// attempts), and the coordinate frame of the scan was lost. So the camera is only switched
    /// off together with the end of the room's session (`endRoom()`). When the session ends is
    /// decided by `SessionLifetimeRules`.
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
        stopCamera()
        heldCapture = nil
        removeFrameMarker()
        activeRoomID = nil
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
        framesAreStalled = false
        cameraReference = nil
        newestFrame = nil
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
        guard activeRoomID != nil else { return }
        // Where the iPad was before the interruption says nothing about where it is afterwards.
        cameraReference = nil
        newestFrame = nil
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

    /// Returns how long to wait until the next reading.
    private func monitorOnce() -> Duration {
        let status = ARSessionStatus.read(from: session)
        apply(status)
        recordFrameLiveness()
        watchTracking(status.trackingCondition)
        checkWorldFrame()
        if worldFrameState == .restoring {
            return ARSessionStatus.restoringInterval
        }
        // After the scan, a short loss of tracking must not slip through between two readings.
        let watchesTracking = activeRoomID != nil && !isCapturing
        return watchesTracking ? ARSessionStatus.trackingWatchInterval : ARSessionStatus.pollingInterval
    }

    /// Tells the state machine how tracking is. After a loss of tracking the marker cannot
    /// vouch for the frame any more, and the frame becomes unverified.
    private func watchTracking(_ reported: TrackingCondition) {
        guard isRunning, activeRoomID != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let frame = session.currentFrame else {
            handle(.trackingObserved(.noFrame))
            return
        }
        if newestFrame?.timestamp != frame.timestamp {
            newestFrame = (frame.timestamp, now)
        }
        let age = now - (newestFrame?.seenAt ?? now)
        handle(.trackingObserved(TrackingCondition.observed(reported, secondsSinceNewestFrame: age)))
    }

    /// Reads the marker from the newest frame and lets the state machine decide.
    /// The frame is used only inside this function.
    private func checkWorldFrame() {
        guard isRunning, activeRoomID != nil, let frameMarker else { return }
        guard let frame = session.currentFrame, frame.timestamp > lastFrameTime else {
            handle(.timePassed)
            return
        }
        lastFrameTime = frame.timestamp
        guard ARSessionStatus.condition(of: frame.camera.trackingState).allowsReadingAnchors else {
            handle(.timePassed)
            return
        }
        guard let marker = frame.anchors.first(where: { $0.identifier == frameMarker.identifier }),
              let deviation = WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: marker.transform) else {
            handle(.markerMissing)
            return
        }
        let camera = frame.camera.transform
        let cameraJumped = cameraReference.map {
            CameraJumpCheck.isJump(before: $0.pose, after: camera, seconds: frame.timestamp - $0.time)
        } ?? false
        if cameraJumped, let reference = cameraReference {
            let moved = simd_distance(reference.pose.columns.3, camera.columns.3)
            let seconds = frame.timestamp - reference.time
            AppLog.record("ar", "camera jump reported: moved \(moved) m in \(seconds) s, marker \(deviation.positionMeters) m off")
        }
        // Only a pose that is known to be in the frame of the scan may become the reference.
        if !deviation.isAboveHeldTrigger, !cameraJumped {
            cameraReference = (frame.timestamp, camera)
        }
        lastMarkerDeviation = deviation

        let stateBefore = worldFrameState
        let action = handle(.markerRead(deviation: deviation, cameraJumped: cameraJumped))
        #if DEBUG
        onMarkerReading?(deviation, stateBefore, action)
        #endif
        if action == .correctOrigin {
            session.setWorldOrigin(relativeTransform: marker.transform)
            // The camera pose changes by the correction. That is the app's own doing too.
            cameraReference = nil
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
        return "[isRunning=\(isRunning) frameAge=\(age)s tracking=\(tracking) frame=\(worldFrameState.rawValue) "
            + "block=\(placementBlockMessage != nil) delegate=\(delegate) configuration=\(configuration)]"
    }

    /// The camera should be on, so a newest frame that keeps getting older means something
    /// else stopped the session, or it was interrupted. Recorded when it begins and when it ends.
    private func recordFrameLiveness() {
        guard isRunning else { return }
        let stalled = (newestFrameAgeSeconds ?? .infinity) > FrameLiveness.stalledAfterSeconds
        guard stalled != framesAreStalled else { return }
        framesAreStalled = stalled
        AppLog.record("ar", (stalled ? "FRAMES STALLED " : "frames arrive again ") + sessionDescription)
    }

    enum FrameLiveness {
        static let stalledAfterSeconds: TimeInterval = 1
    }

    @discardableResult
    private func handle(_ event: WorldFrameEvent) -> WorldFrameAction {
        let action = frameMachine.handle(event, at: ProcessInfo.processInfo.systemUptime)
        if worldFrameState != frameMachine.state {
            AppLog.ar.info("World frame: \(self.worldFrameState.rawValue, privacy: .public) to \(self.frameMachine.state.rawValue, privacy: .public)")
            AppLog.record("ar", "world frame \(worldFrameState.rawValue) to \(frameMachine.state.rawValue) on \(String(describing: event).prefix(260))")
            worldFrameState = frameMachine.state
        }
        if hasGivenUpOnFrame != frameMachine.hasGivenUp {
            hasGivenUpOnFrame = frameMachine.hasGivenUp
        }
        return action
    }

    /// Assigns only what changed, because every assignment to an observed property redraws the views that read it.
    private func apply(_ status: ARSessionStatus) {
        if trackingQuality != status.trackingQuality { trackingQuality = status.trackingQuality }
        if trackingMessage != status.trackingMessage { trackingMessage = status.trackingMessage }
        if meshAnchorCount != status.meshAnchorCount { meshAnchorCount = status.meshAnchorCount }
        if worldMappingStatusDescription != status.worldMappingDescription {
            worldMappingStatusDescription = status.worldMappingDescription
        }
    }
}
