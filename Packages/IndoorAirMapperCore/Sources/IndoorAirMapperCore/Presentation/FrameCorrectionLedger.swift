import Foundation

/// Task 110, fault 1 of review 5: a correction that was not confirmed is taken back, also when
/// the session refused the take-back at that moment.
///
/// Before, the take-back went through the same guard as the correction (the camera delivers
/// frames and the frame is `unverified`). When a check ended because the screen was locked, the
/// app went to the background, the camera stopped, or a configuration was run, the guard said no,
/// the correction stayed, the marker was set on the corrected origin, and the next check judged
/// that frame by the ordinary rule. A correction that was never confirmed could end up confirmed.
///
/// Now a refused take-back is owed. While it is owed no position check runs, so nothing can
/// confirm the corrected frame, and the session manager takes it back as soon as the session
/// allows it (`takeBack`). A new visit (a come back, a new scan) starts afresh.
///
/// Task 114: the marker stays through a correction and the keeper expects it where the correction
/// put it from the move on (`FrameMarkerKeeper`), so after an interruption or a run of the
/// configuration the keeper puts the corrected origin back, and the take-back from the marker's
/// reading still lands on the frame before. The app always says so
/// (`correctionApplied(_:keptByTheMarkerKeeper: true)`), so a lost frame waits for the session. Only
/// without it (task 110's marker set anew, kept for the tests) does a frame lost before the marker
/// was set on the corrected origin leave nothing to take back.
public struct FrameCorrectionLedger: Equatable, Sendable {
    /// Every correction applied on this visit, newest last, for diagnostics.
    public private(set) var applied: [FrameCorrection] = []
    /// The correction that was not confirmed and could not be taken back yet.
    public private(set) var owed: FrameCorrection?
    public private(set) var takenBack = 0
    /// True once the marker was set on the origin as the last correction left it.
    public private(set) var markerIsOnTheCorrectedOrigin = false

    /// The frame this ledger belongs to (`scanGeneration`). Every run that starts a new frame (a scan, a come back,
    /// Find the Room, Line Up by Corners) starts a new ledger, and the run throws away whatever the origin carried.
    public let generation: Int

    public init(generation: Int = 0) {
        self.generation = generation
    }

    /// True when a correction made under `generation` belongs to this frame.
    public func isOfTheFrame(_ generation: Int) -> Bool {
        generation == self.generation
    }

    public enum TakeBack: Equatable, Sendable {
        case nothingOwed
        /// The session is not in a state for it (camera off, the frame being put back onto the
        /// marker). Ask again on the next look of the monitor.
        case waitForTheSession
        case takeBackNow(FrameCorrection)
    }

    /// Task 114: `keptByTheMarkerKeeper` is true when the keeper expects the marker where the correction put it from
    /// the move on (`FrameMarkerKeeper`), so the corrected origin is never lost while the marker is there: a frame
    /// that is lost then waits for the session instead of dropping the take-back.
    public mutating func correctionApplied(_ correction: FrameCorrection, keptByTheMarkerKeeper: Bool = false) {
        applied.append(correction)
        markerIsOnTheCorrectedOrigin = keptByTheMarkerKeeper
    }

    public mutating func markerWasSetAnew() {
        markerIsOnTheCorrectedOrigin = true
    }

    /// A check passed after the correction.
    public mutating func confirmed() {
        owed = nil
    }

    /// The check after `correction` (made under `generation`) did not confirm it, and the take-back was refused.
    /// Review of task 110, should-fix 1: a check that ends after a new frame began (Find the Room during its sleep)
    /// never makes its correction owed in the new frame, since the run that began it threw that correction away;
    /// taking it back there would move a frame it never moved. Returns whether it is owed.
    @discardableResult
    public mutating func mustTakeBack(_ correction: FrameCorrection, madeInGeneration: Int) -> Bool {
        guard isOfTheFrame(madeInGeneration) else { return false }
        owed = correction
        return true
    }

    public mutating func tookBack() {
        if owed != nil { owed = nil }
        takenBack += 1
    }

    /// The origin that the correction made is gone (the frame was lost before the marker was set
    /// on it).
    public mutating func originWasLost() {
        owed = nil
    }

    /// No position check while the frame may still carry a correction nobody confirmed.
    public var blocksAPositionCheck: Bool {
        owed != nil
    }

    public func takeBack(isCameraLive: Bool, frameState: WorldFrameState) -> TakeBack {
        guard let owed else { return .nothingOwed }
        if frameState == .lost, !markerIsOnTheCorrectedOrigin { return .nothingOwed }
        guard isCameraLive, frameState == .unverified else { return .waitForTheSession }
        return .takeBackNow(owed)
    }
}
