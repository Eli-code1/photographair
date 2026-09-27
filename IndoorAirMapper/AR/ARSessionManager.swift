import ARKit
import IndoorAirMapperCore
import Observation

/// Whether positions from the session can be trusted to be in the coordinate frame of the room scan.
enum WorldFrameState: Equatable {
    /// No room scan owns the session. Nothing may be placed.
    case notEstablished
    /// The session is in the coordinate frame of the scan of `activeRoomID`.
    case held
    /// The configuration was just changed and the frame is being put back. Lasts a fraction of a second.
    case restoring
    /// The frame of the scan could not be put back. Positions would not line up with the room.
    case lost
}

/// Owns the single ARSession of the app (spec §7, design decision D3).
///
/// RoomPlan, scene reconstruction, annotation placement, HVAC detection, and photo poses all use
/// `session`. Every position the app stores is expressed in the world coordinate frame that this
/// session had while the room was scanned. A second ARSession would have its own world origin,
/// and positions from the two would not line up.
@MainActor
@Observable
final class ARSessionManager {
    /// Shown when `worldFrameState` is `lost`.
    static let worldFrameLostMessage = "The iPad lost its position in the scanned room, so new positions would not "
        + "line up with the room.\n\nYour room scan is still saved.\n\nScan the room again to place annotations."

    let session: ARSession

    /// Room whose coordinate frame the session currently holds.
    private(set) var activeRoomID: UUID?
    private(set) var worldFrameState: WorldFrameState = .notEstablished
    private(set) var trackingQuality: TrackingQuality = .unknown
    /// Spec §137 text while tracking is reduced, nil while tracking is normal or not started.
    private(set) var trackingMessage: String?
    private(set) var meshAnchorCount = 0
    private(set) var worldMappingStatusDescription = ARSessionStatus.noFrameDescription

    /// False while the camera is off. The last frame stays readable then, but it is old.
    @ObservationIgnored private var isRunning = false
    /// True once the session has been started at least once since the app launched.
    @ObservationIgnored private var hasRunBefore = false
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var restoreTask: Task<Bool, Never>?
    /// An anchor placed on the world origin of the scan. See `WorldFrameRestorer`.
    @ObservationIgnored private var frameMarker: ARAnchor?

    /// Spec §8 check. False in the simulator and on iPads without LiDAR.
    static var isLiDARSupported: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
    }

    init() {
        session = ARSession()
    }

    var currentFrame: ARFrame? {
        session.currentFrame
    }

    /// False when tracking is not available, and also while the coordinate frame of the scan is
    /// not in place. Reads the newest frame instead of the polled value, so a placement made right
    /// after tracking was lost is refused even if the next poll has not happened yet.
    var isPlacementAllowed: Bool {
        guard isRunning, worldFrameState == .held else { return false }
        switch ARSessionStatus.read(from: session).trackingQuality {
        case .normal, .limited:
            return true
        case .notAvailable, .unknown:
            return false
        }
    }

    /// Marks the room that owns the coordinate frame. Call this before RoomPlan starts the session.
    func beginRoom(_ roomID: UUID) {
        restoreTask?.cancel()
        restoreTask = nil
        removeFrameMarker()
        startFreshFrameIfNeeded()
        activeRoomID = roomID
        worldFrameState = .held
        // RoomPlan starts the session itself, right after this call.
        isRunning = true
        AppLog.ar.info("AR session now holds the coordinate frame of room \(roomID.uuidString, privacy: .public)")
        startPolling()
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
        // longer carried along by the next configuration change, which `WorldFrameRestorer` needs.
        session.run(session.configuration ?? ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        AppLog.ar.info("AR session reset for a new room scan")
    }

    /// Remembers the coordinate frame of the scan. Call this when the scan is about to be stopped,
    /// before `runAnnotationConfiguration()`.
    func markScanFrame() {
        removeFrameMarker()
        let marker = ARAnchor(name: WorldFrameRestorer.markerName, transform: matrix_identity_float4x4)
        session.add(anchor: marker)
        frameMarker = marker
    }

    /// World tracking with classified scene reconstruction and plane detection, for annotation.
    ///
    /// Returns at once. The coordinate frame is back in place a fraction of a second later, and
    /// `isPlacementAllowed` is false until then. Use `waitForWorldFrame()` to wait for it.
    func runAnnotationConfiguration() {
        guard ARWorldTrackingConfiguration.isSupported else {
            AppLog.ar.notice("World tracking is not supported here. The annotation configuration was not started.")
            return
        }
        let configuration = Self.annotationConfiguration(continuing: session.configuration)
        let lastFrame = session.currentFrame.map { (time: $0.timestamp, camera: $0.camera.transform) }

        // RoomPlan and annotations must share the same ARSession, and this call must not pass
        // .resetTracking or .removeExistingAnchors. Either option (or starting a new session here)
        // would invalidate the common world coordinate frame, and every annotation placed afterwards
        // would no longer line up with the scanned room geometry.
        session.run(configuration)
        isRunning = true
        hasRunBefore = true
        startPolling()

        restoreTask?.cancel()
        restoreTask = nil
        guard activeRoomID != nil else {
            worldFrameState = .notEstablished
            return
        }
        guard let frameMarker else {
            // Without the marker there is no way to tell where the frame of the scan went.
            AppLog.ar.error("Annotation configuration started without a marked scan frame")
            worldFrameState = .lost
            return
        }
        worldFrameState = .restoring
        let restorer = WorldFrameRestorer(
            session: session,
            markerID: frameMarker.identifier,
            lastFrameTime: lastFrame?.time ?? 0,
            lastCameraTransform: lastFrame?.camera
        )
        restoreTask = Task { [weak self] in
            let restored = await restorer.restore()
            guard !Task.isCancelled else { return false }
            self?.worldFrameState = restored ? .held : .lost
            return restored
        }
    }

    /// Suspends until the coordinate frame is back in place after `runAnnotationConfiguration()`.
    /// Returns false when it could not be put back.
    func waitForWorldFrame() async -> Bool {
        if let restoreTask {
            return await restoreTask.value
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

    /// Switches the camera off. The room keeps the coordinate frame, so
    /// `runAnnotationConfiguration()` can continue it later.
    func pause() {
        restoreTask?.cancel()
        restoreTask = nil
        if worldFrameState == .restoring {
            worldFrameState = .lost
        }
        session.pause()
        isRunning = false
        stopPolling()
        apply(ARSessionStatus.notRunning)
        AppLog.ar.info("AR session paused")
    }

    /// Pauses the session and releases the coordinate frame. Positions from the next session will
    /// be in a different frame, so nothing may be placed for this room until it is scanned again.
    func endRoom() {
        pause()
        removeFrameMarker()
        activeRoomID = nil
        worldFrameState = .notEstablished
    }

    private func removeFrameMarker() {
        if let frameMarker {
            session.remove(anchor: frameMarker)
        }
        frameMarker = nil
    }

    // MARK: - Status polling

    // RoomPlan may install itself as the ARSession delegate while it captures, so delegate
    // callbacks cannot be relied on during a scan. The status is polled from the newest frame
    // instead (design decision D3).
    private func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshStatus()
                try? await Task.sleep(for: ARSessionStatus.pollingInterval)
            }
        }
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func refreshStatus() {
        apply(ARSessionStatus.read(from: session))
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
