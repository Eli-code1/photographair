import Foundation
import simd

// Task 110 (the AR review "Finding the room again", option B1): after Apple's saved map found the
// room, the walls and the floor the depth sensor sees are slid onto the saved room
// (`FrameCorrectionEstimator`), so the come back measures and removes what is left of the
// offset instead of only passing or failing it. It replaces the height-only true floor shift on
// a come back: the height is corrected from the floor itself.

/// Whether a come back puts the frame back, and by how much at most.
public enum ComeBackCorrection {
    /// Tight limits to start with (the review): a larger offset is not corrected, and the come
    /// back goes on as before. Apple's map either finds the room to within centimeters or is off by
    /// far more (up to 1 m in build 73); only the first is safe to correct without a person.
    public static let largestShiftMeters: Float = 0.30
    public static let largestTurnDegrees: Float = 5

    public enum Reason: String, Equatable, Sendable {
        /// Switched off by the launch argument (debug builds only).
        case switchedOff
        /// The session was not started from the saved map.
        case notAComeBack
        /// One correction per check.
        case alreadyCorrected
        /// The samples of the settle lie on the room already (under 2 cm and 0.3 degrees).
        case notNeeded
        /// The settle saw too little, or what it saw doesn't fit the walls well enough.
        case cannotTell
        /// More than 30 cm or 5 degrees.
        case outsideTheLimits
    }

    public enum Decision: Equatable, Sendable {
        case apply(FrameCorrection)
        case none(Reason, detail: String)

        public var correction: FrameCorrection? {
            if case .apply(let correction) = self { return correction }
            return nil
        }
    }

    public static func decision(
        estimate: FrameCorrectionEstimate, isComeBack: Bool, isEnabled: Bool, correctionsSoFar: Int
    ) -> Decision {
        guard isEnabled else { return .none(.switchedOff, detail: "") }
        guard isComeBack else { return .none(.notAComeBack, detail: "") }
        guard correctionsSoFar < FrameVerificationRules.maximumCorrectionsPerAttempt else { return .none(.alreadyCorrected, detail: "") }
        switch estimate {
        case .notNeeded:
            return .none(.notNeeded, detail: "")
        case .cannotTell(let reason):
            return .none(.cannotTell, detail: reason.rawValue)
        case .correction(let correction):
            guard isWithinTheLimits(correction) else {
                return .none(.outsideTheLimits, detail: sizeText(correction))
            }
            return .apply(correction)
        }
    }

    public static func isWithinTheLimits(_ correction: FrameCorrection) -> Bool {
        correction.movedMeters.isFinite && correction.yawDegrees.isFinite
            && correction.movedMeters <= largestShiftMeters && abs(correction.yawDegrees) <= largestTurnDegrees
    }

    /// "shift=0.031 m (x=-0.020 y=0.012 z=0.021) turn=0.6 degrees wallSamples=412 residual=0.012 m"
    public static func sizeText(_ correction: FrameCorrection) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        func number(_ value: Float, _ digits: Int = 3) -> String { String(format: "%.\(digits)f", locale: locale, value) }
        return "shift=\(number(correction.movedMeters)) m (x=\(number(correction.shift.x)) y=\(number(correction.shift.y)) "
            + "z=\(number(correction.shift.z))) turn=\(number(correction.yawDegrees, 2)) degrees "
            + "wallSamples=\(correction.matchedWallSamples) residual=\(number(correction.residualMeters)) m"
    }

    /// The flight recorder's line for every come back check, so that iPad sessions show how far
    /// off Apple's map really was.
    public static func recordLine(_ decision: Decision, settleSamples: Int) -> String {
        switch decision {
        case .apply(let correction):
            return "come back correction: applied \(sizeText(correction)) settleSamples=\(settleSamples)"
        case .none(let reason, let detail):
            return "come back correction: none reason=\(reason.rawValue)" + (detail.isEmpty ? "" : " \(detail)") + " settleSamples=\(settleSamples)"
        }
    }
}

/// The depth samples taken while the pose settles before a come back's check (`PoseSettling`), so
/// the estimate is ready when the settle ends and adds no wait. Samples from before the frame
/// changed, or from before the pose last began to be steady, are dropped: they were taken in a
/// frame that moved since.
public struct SettleSamples: Sendable {
    public private(set) var samples: [ScanAlignmentSample] = []
    /// The ways the camera looked for them, a few degrees apart at least.
    public private(set) var views: [SIMD3<Float>] = []
    private var stamp: FrameStamp?
    private var steadySince: TimeInterval?

    public init() {}

    /// `steadySince` is when the pose last began to be steady (`PoseSettling.steadySince`), nil
    /// while it is not.
    public mutating func add(_ batch: DepthSampleBatch, stamp current: FrameStamp, steadySince current0: TimeInterval?) {
        guard let current0 else {
            reset()
            return
        }
        if current != stamp || current0 != steadySince {
            reset()
            stamp = current
            steadySince = current0
        }
        guard batch.hadDepth, !batch.samples.isEmpty else { return }
        samples = FrameVerificationRules.limited(samples + batch.samples)
        if let heading = batch.heading {
            views = FrameVerificationAttempt.distinct(views + [heading])
        }
    }

    /// The samples, when they were taken under `current` and the settle that is still going on.
    public func samples(for current: FrameStamp, steadySince current0: TimeInterval?) -> [ScanAlignmentSample] {
        current == stamp && current0 == steadySince && current0 != nil ? samples : []
    }

    public mutating func reset() {
        samples = []
        views = []
        stamp = nil
        steadySince = nil
    }
}

/// Task 110: the drawn markers are shifted by the true floor (`TrueFloorShift`) only while no
/// correction of the frame is in force. A come back that put the frame back corrected the height
/// from the floor itself, so nothing is shifted on top of it.
public extension TrueFloorShift {
    static func shift(after result: ScanAlignmentResult, inForce: Double, frameWasCorrected: Bool) -> Double {
        frameWasCorrected ? 0 : shift(after: result, inForce: inForce)
    }
}

/// What a come back measured, for the self test `comeBack`, the iPad drive and the recorder (the
/// review's success measures): time to placing, whether the room was found, the correction, the
/// two corners.
public struct ComeBackMeasures: Equatable, Sendable {
    public enum CornerUse: String, Equatable, Sendable {
        case notOffered, offered, used, linedUp, checkFailed
    }

    public var foundAfterSeconds: TimeInterval?
    public var placingOpenedAfterSeconds: TimeInterval?
    public var correction: FrameCorrection?
    public var correctionNone: ComeBackCorrection.Reason?
    public var correctionConfirmed: Bool?
    public var corners: CornerUse = .notOffered

    public init() {}

    public var roomWasFound: Bool {
        foundAfterSeconds != nil || corners == .linedUp
    }

    public mutating func decided(_ decision: ComeBackCorrection.Decision) {
        switch decision {
        case .apply(let applied):
            correction = applied
            correctionNone = nil
            correctionConfirmed = nil
        case .none(let reason, _):
            // A correction decided earlier in the visit stays the one measured.
            if correction == nil { correctionNone = reason }
        }
    }

    public var recordLine: String {
        let locale = Locale(identifier: "en_US_POSIX")
        func seconds(_ value: TimeInterval?) -> String { value.map { String(format: "%.1f", locale: locale, $0) } ?? "none" }
        let fix: String
        if let correction {
            fix = "correction=applied \(ComeBackCorrection.sizeText(correction)) confirmed=\(correctionConfirmed.map(String.init) ?? "pending")"
        } else {
            fix = "correction=none reason=\(correctionNone?.rawValue ?? "noCheck")"
        }
        return "come back measures: placingOpened=\(seconds(placingOpenedAfterSeconds)) s found=\(roomWasFound) "
            + "foundAfter=\(seconds(foundAfterSeconds)) s \(fix) corners=\(corners.rawValue)"
    }
}
