import Foundation

/// What the detection pipeline does with the newest camera frame on one timer tick.
public enum HVACFrameDecision: String, Equatable, Sendable {
    case process
    /// The session holds the coordinate frame of another room (or none).
    case skipOtherRoom
    /// Positions determined now would not be in the frame of the scan: the session is not running,
    /// the frame is not held, or tracking is not usable (docs/AR-SESSION-RULES.md rule 7).
    case skipSamplingNotAllowed
    /// Limited tracking makes raycasts drift, and an unstable position would only add noise to the tracker.
    case skipTrackingNotNormal
    /// The timer ran faster than the camera, or the camera stopped.
    case skipNoNewFrame
    /// A detection is still running. The frame is dropped, never queued (spec §45).
    case skipBusy
    /// Task 91: the search rests from Finish until the completion screen shows, while RoomPlan works out the room.
    /// In two developer self tests the camera stopped 1.3 to 2.3 s after Finish while the vent model was busy on
    /// the Neural Engine, and the scan then could not be checked.
    case skipPaused
}

public enum HVACPipelinePolicy {
    /// The order matters only for the counts the self test prints: the first reason that applies is reported.
    public static func decide(
        isPaused: Bool = false,
        isDetectionRunning: Bool,
        isSamplingAllowed: Bool,
        activeRoomMatches: Bool,
        trackingIsNormal: Bool,
        frameIsNew: Bool
    ) -> HVACFrameDecision {
        if isPaused { return .skipPaused }
        if !activeRoomMatches { return .skipOtherRoom }
        if !isSamplingAllowed { return .skipSamplingNotAllowed }
        if !trackingIsNormal { return .skipTrackingNotNormal }
        if !frameIsNew { return .skipNoNewFrame }
        if isDetectionRunning { return .skipBusy }
        return .process
    }

    /// `startedAt` is when the running detection started, nil when none runs. Same clock as `now`.
    public static func isDetectionOverdue(startedAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let startedAt else { return false }
        return now - startedAt >= HVACDetectionConstants.detectionTimeoutSeconds
    }
}

/// When hvac-candidates.json is written: whenever the list changed, but at most once every
/// `minimumIntervalSeconds`, and once more when the pipeline stops if a change is still unsaved.
/// A scan can change the list twice a second, and each save rewrites the whole file.
public struct HVACCandidateSaveSchedule: Sendable {
    public static let minimumIntervalSeconds: TimeInterval = 2

    private var hasUnsavedChanges = false
    private var lastSave: TimeInterval?

    public init() {}

    public mutating func markChanged() {
        hasUnsavedChanges = true
    }

    /// True when a save is due now. Assumes the caller then saves.
    public mutating func shouldSave(now: TimeInterval) -> Bool {
        guard hasUnsavedChanges else { return false }
        if let lastSave, now - lastSave < Self.minimumIntervalSeconds { return false }
        hasUnsavedChanges = false
        lastSave = now
        return true
    }

    /// The save that `shouldSave` asked for failed: it is due again after the interval, and at the stop.
    public mutating func markSaveFailed() {
        hasUnsavedChanges = true
    }

    public mutating func shouldSaveOnStop() -> Bool {
        defer { hasUnsavedChanges = false }
        return hasUnsavedChanges
    }

}

public extension HVACPipelinePolicy {
    /// Audit PIPE-3: a result whose picture was taken more than `maximumResultAgeSeconds` ago is not placed. Its corners
    /// are cast along that picture's own rays, so the age no longer moves them; the limit keeps a picture the iPad has
    /// long turned away from (a slow first prediction, a busy moment) from reaching the tracker.
    static func isResultTooOld(frameUptime: TimeInterval, now: TimeInterval) -> Bool {
        let age = now - frameUptime
        return !age.isFinite || age > HVACDetectionConstants.maximumResultAgeSeconds
    }
}
