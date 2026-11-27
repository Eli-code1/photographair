import Foundation
import simd

/// Task 114: where the marker of the frame should read, so the marker keeper and a come back correction agree.
///
/// Before, a correction removed the marker, moved the origin, and set a new marker on the moved origin 0.2 s later; a
/// take-back moved the origin by the inverse of the correction. Found on the owner's iPad with build 99: after the
/// correction ARKit lined its frame up with the saved map again (a camera jump of 0.155 m), the keeper put the origin
/// back by 0.110 m, and the take-back then moved by the inverse. Moving by the inverse lands on the frame before the
/// correction only when nothing else moved the origin meanwhile; had the take-back come between ARKit's move and the
/// keeper's, it would have landed 0.11 m the other way. And between the move and the new marker, the keeper held
/// nothing at all.
///
/// Now the marker stays for the whole visit (the scan's, the saved map's, or the one set on the corners), and what
/// moves is where the keeper expects it:
///
/// | Moment | The keeper expects the marker |
/// |---|---|
/// | a new marker, a new visit | on the origin (identity), as before task 114 |
/// | a correction C is applied | where it reads after the move: inverse(C) times what it read the moment before |
/// | the correction is confirmed | still there, for the rest of the visit |
/// | the correction is taken back | where it expected it before the correction; the take-back moves the origin so the marker reads exactly what it read the moment before the correction, from what it reads now, whatever ARKit or the keeper did to the origin meanwhile |
///
/// The keeper's own put-back moves the origin so the marker reads what is expected (`putBack`), and how far the marker
/// is off is the size of that move (`deviation`), the same numbers as before while it expects identity.
public struct FrameMarkerKeeper: Equatable, Sendable {
    /// The correction the origin carries.
    public struct Correction: Equatable, Sendable {
        public let correction: FrameCorrection
        /// What the marker read the moment before the correction: a take-back goes back exactly there.
        public let markerBefore: simd_float4x4
        /// What the keeper expected before the correction.
        public let expectedBefore: simd_float4x4
        public internal(set) var isConfirmed: Bool
    }

    /// Where the marker should read in the frame the app keeps.
    public private(set) var expected: simd_float4x4 = matrix_identity_float4x4
    public private(set) var inForce: Correction?

    public init() {}

    // MARK: - Review of task 114, must-fix 1: the frames right after the app's own move

    /// Frames up to this long after the app moved the origin are not read (`AppOriginMove`).
    public static let staleSecondsAfterAnOriginMove: TimeInterval = AppOriginMove.settleSeconds

    /// Whether the keeper may read the marker from a camera frame captured at `frameTime` (`AppOriginMove.isSettled`).
    public static func isReadable(frameTime: TimeInterval, originMovedAtFrameTime: TimeInterval?) -> Bool {
        AppOriginMove.isSettled(frameTime: frameTime, originMovedAtFrameTime: originMovedAtFrameTime)
    }

    /// Second review minor 5: what the keeper does with a camera frame, the one decision `ARSessionManager.checkWorldFrame`
    /// and `markerReading` both take.
    public enum Look: Equatable, Sendable {
        /// Read the marker from it.
        case read
        /// Don't: tracking doesn't allow reading anchors, or the frame is from right after the app's own move. The
        /// monitor counts it as time passing, and a correction, take-back or shift goes from the keeper's numbers.
        case skip
    }

    public static func look(frameTime: TimeInterval, originMovedAtFrameTime: TimeInterval?, trackingAllowsReading: Bool) -> Look {
        trackingAllowsReading && isReadable(frameTime: frameTime, originMovedAtFrameTime: originMovedAtFrameTime) ? .read : .skip
    }

    /// The reading a correction, a take-back or a shift goes from: nil when there is no marker or the keeper's `look`
    /// skips the frame. Then the keeper's own numbers stand in, which are exact right after an app move.
    public static func reading(
        of marker: simd_float4x4?, frameTime: TimeInterval, originMovedAtFrameTime: TimeInterval?, trackingAllowsReading: Bool
    ) -> simd_float4x4? {
        guard let marker,
              look(frameTime: frameTime, originMovedAtFrameTime: originMovedAtFrameTime, trackingAllowsReading: trackingAllowsReading) == .read
        else { return nil }
        return marker
    }

    /// The change for `setWorldOrigin(relativeTransform:)` that makes the marker read what is expected. While the
    /// keeper expects identity, that is the marker's own transform (`WorldOriginChange.ontoTheMarker`).
    public func putBack(markerReads observed: simd_float4x4) -> simd_float4x4 {
        expected == matrix_identity_float4x4 ? WorldOriginChange.ontoTheMarker(at: observed) : observed * expected.inverse
    }

    /// How far the origin is from where the keeper keeps it: the size of the move `putBack` would make. Nil when a
    /// number is not a number.
    public func deviation(markerReads observed: simd_float4x4) -> WorldFrameDeviation? {
        WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: putBack(markerReads: observed))
    }

    /// The app moves the origin by `change` on purpose and keeps it there (the self test's known shift). `observed`
    /// is what the marker reads the moment before, nil when it can't be read (the keeper's numbers stand in).
    public func moving(by change: simd_float4x4, markerReads observed: simd_float4x4?) -> FrameMarkerKeeper {
        var next = self
        let inverse = change.inverse
        next.expected = inverse * (observed ?? expected)
        if let inForce {
            next.inForce = Correction(
                correction: inForce.correction, markerBefore: inverse * inForce.markerBefore,
                expectedBefore: inverse * inForce.expectedBefore, isConfirmed: inForce.isConfirmed
            )
        }
        return next
    }

    /// The change that applies `correction`, and the keeper once the origin has moved. Nil when the change can't be
    /// handed to the session (`WorldOriginChange.checked`). `observed` as in `moving(by:markerReads:)`.
    public func applying(_ correction: FrameCorrection, markerReads observed: simd_float4x4?) -> (change: simd_float4x4, keeper: FrameMarkerKeeper)? {
        guard let change = WorldOriginChange.checked(WorldOriginChange.applying(correction)) else { return nil }
        let before = observed ?? expected
        var next = self
        next.inForce = Correction(correction: correction, markerBefore: before, expectedBefore: expected, isConfirmed: false)
        // The inverse of the change is the correction's own transform.
        next.expected = WorldOriginChange.takingBack(correction) * before
        return (change, next)
    }

    /// The check after the correction passed: it stays.
    public mutating func confirmed() {
        inForce?.isConfirmed = true
    }

    /// How the session manager takes `correction` back: from the marker when the keeper holds that correction
    /// (`takingBack`), or by its inverse when it doesn't (a debug path set a new marker since), as before task 114; the
    /// keeper then stays as it is. Nil when the change can't be handed to the session.
    public func takeBack(_ correction: FrameCorrection, markerReads observed: simd_float4x4?)
        -> (change: simd_float4x4, keeper: FrameMarkerKeeper, byItsInverse: Bool)? {
        if inForce?.correction == correction, let fromTheMarker = takingBack(markerReads: observed) {
            return (fromTheMarker.change, fromTheMarker.keeper, false)
        }
        guard let change = WorldOriginChange.checked(WorldOriginChange.takingBack(correction)) else { return nil }
        return (change, self, true)
    }

    /// Review minor 3, and the second review's minor 1: the recorder line at a put-back of the keeper while a
    /// correction is in force, nil without one. It gives how far the marker read from where it was before the
    /// correction and from where the correction put it, and names the nearer case: ARKit dropped the corrected origin
    /// (it went back to its own frame, as in build 99), or the map moved. Recorder only.
    public func putBackRecordLine(markerReads observed: simd_float4x4) -> String? {
        guard let inForce, let toBefore = WorldFrameDeviation.between(expected: inForce.markerBefore, observed: observed),
              let toCorrected = deviation(markerReads: observed) else { return nil }
        let locale = Locale(identifier: "en_US_POSIX")
        func size(_ off: WorldFrameDeviation) -> String {
            String(format: "%.3f m and %.2f degrees", locale: locale, off.positionMeters, off.yawDegrees)
        }
        let nearer = toBefore.positionMeters < toCorrected.positionMeters ? "so ARKit dropped the corrected origin" : "so the map moved"
        return "keeper puts the corrected origin back (correction \(inForce.isConfirmed ? "confirmed" : "not confirmed yet")): "
            + "the marker read \(size(toBefore)) from where it was before the correction and \(size(toCorrected)) "
            + "from where the correction put it, \(nearer)"
    }

    /// The change that takes the correction in force back, and the keeper once the origin has moved: afterwards the
    /// marker reads exactly what it read the moment before the correction. Nil when nothing is in force or the change
    /// can't be handed to the session. `observed` is what the marker reads now; when it can't be read, the keeper's
    /// numbers stand in, and the change is the inverse of the correction.
    public func takingBack(markerReads observed: simd_float4x4?) -> (change: simd_float4x4, keeper: FrameMarkerKeeper)? {
        guard let inForce else { return nil }
        let now = observed ?? expected
        guard let change = WorldOriginChange.checked(now * inForce.markerBefore.inverse) else { return nil }
        var next = self
        next.expected = inForce.expectedBefore
        next.inForce = nil
        return (change, next)
    }
}

/// Second review of task 114, minors 3 and 5: the one rule for camera frames right after the app moved the world origin
/// (a correction, a take-back, the self test's shift, the keeper's own put-back).
///
/// Measured on the iPad: the camera pose shows a move of the origin in the next frame
/// (`WorldFrameConstants.cameraJumpQuietSecondsAfterOriginMove`), and the depth sampler saw a lag of one frame at most.
/// 0.2 s (12 frames at 60 a second, the old wait before a new marker) is a margin on that, not a measurement. Neither the
/// keeper (`FrameMarkerKeeper.look`) nor the depth samples of a check (`mayTakeDepthSamples`) use such a frame, so no
/// sample lands under the stamp of a frame it wasn't taken in, and the keeper never makes the app's move a second time.
/// Too long only costs time: the keeper sees a drop of ARKit's up to 0.2 s later, and a check waits 0.2 s for samples.
public enum AppOriginMove {
    public static let settleSeconds: TimeInterval = FrameVerificationRules.secondsUntilTheMarkerIsSetAnew

    /// `originMovedAtFrameTime` is the time of the newest camera frame when the app last moved the origin, nil when it
    /// hasn't. The frame of the move itself never counts.
    public static func isSettled(frameTime: TimeInterval, originMovedAtFrameTime: TimeInterval?) -> Bool {
        guard let moved = originMovedAtFrameTime else { return true }
        return frameTime > moved + settleSeconds
    }

    /// Whether the depth sampler may take samples from a frame captured at `frameTime`.
    public static func mayTakeDepthSamples(frameTime: TimeInterval, originMovedAtFrameTime: TimeInterval?) -> Bool {
        isSettled(frameTime: frameTime, originMovedAtFrameTime: originMovedAtFrameTime)
    }
}
