import ARKit
import IndoorAirMapperCore

/// Puts the world coordinate frame of the room scan back after the session configuration changed.
///
/// Why this exists (measured on an iPad Pro with iPadOS 26.5, RoomPlan on a shared ARSession):
/// when the session that RoomPlan captured with is run again with another configuration, ARKit
/// keeps tracking and keeps all anchors in their real places, but it moves the world origin.
/// The numbers of every position determined afterwards would then no longer match the numbers in
/// the scanned room geometry, even though no reset option was passed.
///
/// An anchor that was placed exactly on the world origin of the scan (`markScanFrame()`) makes
/// the move visible: ARKit keeps the anchor in its real place, so after the move the anchor's
/// transform is the pose of the old origin in the new frame. Setting the world origin to that
/// transform puts the frame back exactly, without depending on how the iPad moved in between.
/// If ARKit did not move the origin, the anchor still reads identity and nothing is changed.
@MainActor
struct WorldFrameRestorer {
    static let markerName = "IndoorAirMapper.scanFrameOrigin"

    /// The marker counts as back on the origin within these limits (2 mm, about 0.1 degree).
    static let translationToleranceMeters: Float = 0.002
    static let rotationTolerance: Float = 0.002
    /// Frames in a row that must show the marker on the origin before the frame counts as restored.
    static let requiredStableFrames = 15
    /// ARKit needs a few frames to apply a new world origin. A second correction is not tried before that.
    static let secondsBetweenCorrections: TimeInterval = 0.25
    /// Normally the frame is back within half a second. When tracking is poor at that moment the
    /// marker cannot be read, and after this long the frame counts as lost. Running the
    /// annotation configuration again starts a new attempt.
    static let timeLimitSeconds: TimeInterval = 10
    static let checkInterval: Duration = .milliseconds(15)

    /// Safety net for the case that ARKit moved the origin but did not carry the marker along
    /// (seen once, after a session reset with a newly created configuration). The camera cannot
    /// really have moved farther than this between the last frame before the change and a frame
    /// after it: a fixed allowance plus a fast walking speed times the time between the frames.
    static let cameraJumpAllowanceMeters: Float = 0.05
    static let fastestPlausibleSpeedMetersPerSecond: Float = 1.5

    let session: ARSession
    let markerID: UUID
    /// Timestamp of the last frame before the configuration was changed.
    let lastFrameTime: TimeInterval
    /// Camera pose in that frame, in the coordinate frame of the scan.
    let lastCameraTransform: simd_float4x4?

    /// Returns true when the frame of the scan is in place again.
    func restore() async -> Bool {
        let start = Date()
        var lastCorrection = Date.distantPast
        var lastSeenFrame = lastFrameTime
        var stableFrames = 0
        var corrections = 0

        while Date().timeIntervalSince(start) < Self.timeLimitSeconds {
            if Task.isCancelled { return false }
            if let reading = readMarker(after: lastSeenFrame) {
                lastSeenFrame = reading.timestamp
                if Self.isOnOrigin(reading.transform) {
                    if corrections == 0, stableFrames == 0, cameraJumped(in: reading) {
                        // The marker says nothing moved, the camera says the origin moved.
                        // The marker cannot be trusted, so the frame of the scan is unknown.
                        AppLog.ar.error("World origin moved without the marker. The frame of the scan is lost.")
                        return false
                    }
                    stableFrames += 1
                    if stableFrames >= Self.requiredStableFrames {
                        AppLog.ar.info("World frame of the scan is in place, corrections: \(corrections, privacy: .public)")
                        return true
                    }
                } else {
                    stableFrames = 0
                    if Date().timeIntervalSince(lastCorrection) > Self.secondsBetweenCorrections {
                        session.setWorldOrigin(relativeTransform: reading.transform)
                        lastCorrection = Date()
                        corrections += 1
                        let distance = simd_length(reading.transform.columns.3.xyz)
                        AppLog.ar.info("World origin had moved \(distance, privacy: .public) m, put back")
                    }
                }
            }
            try? await Task.sleep(for: Self.checkInterval)
        }
        AppLog.ar.error("World frame of the scan could not be restored within the time limit")
        return false
    }

    /// The marker as the newest frame shows it. Nil when there is no new frame, when tracking is
    /// not normal (the anchor is not reliable then), or when the marker is not in the frame.
    /// The frame is used only inside this function.
    private func readMarker(after timestamp: TimeInterval) -> MarkerReading? {
        guard let frame = session.currentFrame, frame.timestamp > timestamp else { return nil }
        guard case .normal = frame.camera.trackingState else { return nil }
        guard let marker = frame.anchors.first(where: { $0.identifier == markerID }) else { return nil }
        return MarkerReading(timestamp: frame.timestamp, transform: marker.transform, camera: frame.camera.transform)
    }

    private func cameraJumped(in reading: MarkerReading) -> Bool {
        guard let lastCameraTransform else { return false }
        let moved = simd_distance(reading.camera.columns.3.xyz, lastCameraTransform.columns.3.xyz)
        let seconds = Float(max(reading.timestamp - lastFrameTime, 0))
        return moved > Self.cameraJumpAllowanceMeters + Self.fastestPlausibleSpeedMetersPerSecond * seconds
    }

    private struct MarkerReading {
        var timestamp: TimeInterval
        var transform: simd_float4x4
        var camera: simd_float4x4
    }

    static func isOnOrigin(_ transform: simd_float4x4) -> Bool {
        let translation = simd_length(transform.columns.3.xyz)
        let difference = transform - matrix_identity_float4x4
        let rotation = [difference.columns.0.xyz, difference.columns.1.xyz, difference.columns.2.xyz]
            .map { simd_reduce_max(simd_abs($0)) }
            .max() ?? 0
        return translation < translationToleranceMeters && rotation < rotationTolerance
    }
}

private extension SIMD4<Float> {
    var xyz: SIMD3<Float> {
        SIMD3(x, y, z)
    }
}
