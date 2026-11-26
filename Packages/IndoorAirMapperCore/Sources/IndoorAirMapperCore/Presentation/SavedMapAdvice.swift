import Foundation

/// Build 75: a room whose saved map came from somewhere other than its scan has no way out by
/// itself. Old builds wrote over the map of the scan when a camera screen closed, so the position
/// check fails on every visit (room D893 on the owner's iPad, `session=unknown`). The check stays
/// as strict as it is. What changes is that the screen says what fixes it.

/// Where the saved map of a room came from, by its world-map.json.
public enum SavedMapOrigin: String, Equatable, Sendable {
    /// Marked as taken in the session of the scan.
    case theScan
    /// A map without that mark: nothing says it is the map of the scan.
    case notKnown
    /// The room has no saved map.
    case noMap

    public init(onDisk: WorldMapOnDisk?) {
        guard let onDisk else {
            self = .noMap
            return
        }
        self = onDisk.record?.session == .scan ? .theScan : .notKnown
    }
}

/// The line and the button the annotation screen adds.
public struct SavedMapOffer: Equatable, Sendable {
    public var line: String
    public var buttonTitle: String
}

public enum SavedMapAdvice {
    public static let line = "This room's saved map may be off: scan it again to place things here."
    public static let scanAsNewRoomTitle = "Scan as New Room"
    /// Sequences of checks that fail on a map marked as the scan's before the offer shows.
    public static let failedSequencesForAnyMap = 2

    /// Whether a sequence of position checks ended in a check that really failed. A check that
    /// could not run, or that was broken off, says nothing about the map.
    public static func sequenceFailed(lastOutcome: FrameVerificationOutcome?, isFrameVerified: Bool) -> Bool {
        guard !isFrameVerified else { return false }
        switch lastOutcome {
        case .failed, .correctionTakenBack, .correctionStillToTakeBack:
            return true
        case .passed, .couldNotRun, .sawTooLittle, .sawTooLittleButItDisagrees, .brokenOff, nil:
            return false
        }
    }

    /// `canScanFromHere` is false where no scan flow opens behind the screen (placing the CO2
    /// sensor, the camera screen right after a scan). `canRescanInPlace` is `ScanRules.canRescanInPlace`.
    public static func offer(
        origin: SavedMapOrigin, failedSequences: Int, isFrameVerified: Bool, isConfirming: Bool,
        canScanFromHere: Bool, canRescanInPlace: Bool
    ) -> SavedMapOffer? {
        guard canScanFromHere, !isFrameVerified, !isConfirming else { return nil }
        let needed: Int
        switch origin {
        case .notKnown: needed = 1
        case .theScan: needed = failedSequencesForAnyMap
        case .noMap: return nil
        }
        guard failedSequences >= needed else { return nil }
        return SavedMapOffer(line: line, buttonTitle: canRescanInPlace ? RoomFirstButtonRule.scanAgainTitle : scanAsNewRoomTitle)
    }
}
