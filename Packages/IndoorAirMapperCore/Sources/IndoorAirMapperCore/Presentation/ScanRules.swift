import Foundation

/// Rules of the scan flow that need no camera (spec §84: views contain no domain logic).
public enum ScanRules {
    /// "Finish Room" stays disabled this long. Every scan whose room model did not line up with
    /// the camera view on the test device was a capture of about 8 seconds.
    public static let minimumCaptureSeconds: TimeInterval = 12

    static let rescanSuffix = " (rescan)"

    /// A new scan gives the room a new coordinate frame. Everything the user placed in the old
    /// frame would no longer line up, so a room with annotations is never scanned again in place.
    /// Rejected HVAC candidates do not count: they are notes to the detector, not placed by the user.
    public static func canRescanInPlace(annotations: RoomAnnotations) -> Bool {
        annotations.samplers.isEmpty
            && annotations.hvac.isEmpty
            && annotations.measurements.isEmpty
            && annotations.referencePoints.isEmpty
            && annotations.photos.isEmpty
    }

    /// Name of the room that is created instead of scanning an annotated room again.
    public static func rescanRoomName(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines) + rescanSuffix
    }

    public static let modelFileMissingNote = "The 3D model file for this room is missing. Export needs it. "
        + "Scan the room again as a new room to create it."

    /// True for a room that was scanned with RoomPlan but has no room.usdz, for example because
    /// the app was closed while the file was being written.
    public static func isModelFileMissing(geometrySource: GeometrySource?, hasModelFile: Bool, storeKeepsFiles: Bool) -> Bool {
        storeKeepsFiles && geometrySource == .roomPlan && !hasModelFile
    }

    /// Whole seconds left until "Finish Room" is enabled, rounded up. A time that is not a real
    /// duration counts as no time elapsed.
    public static func secondsUntilFinishIsAllowed(elapsedSeconds: TimeInterval) -> Int {
        let elapsed = elapsedSeconds.isFinite ? max(elapsedSeconds, 0) : 0
        return Int(max(minimumCaptureSeconds - elapsed, 0).rounded(.up))
    }

    public static func isFinishAllowed(elapsedSeconds: TimeInterval) -> Bool {
        secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds) == 0
    }

    /// "Keep scanning: 8 s" while finishing is not allowed yet, nil afterwards.
    public static func finishHint(elapsedSeconds: TimeInterval) -> String? {
        let remaining = secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds)
        return remaining > 0 ? "Keep scanning: \(remaining) s" : nil
    }
}
