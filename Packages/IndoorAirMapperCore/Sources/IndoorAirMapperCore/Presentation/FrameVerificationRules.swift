import Foundation

/// How one attempt to confirm the position of the iPad in the room is run.
///
/// While the attempt runs, the app takes raycast samples of the walls and the floor twice a
/// second and compares all of them with the saved room model (`ScanAlignmentCheck`). The user
/// looks around meanwhile. The result of the check that was stored after the scan is never
/// used for this: it says that the frame was right then, not that it is right now.
public enum FrameVerificationRules {
    /// An attempt that has not passed by now has failed. Looking at two walls and the floor
    /// takes a few seconds. The value is a judgment, not a measurement.
    public static let timeLimitSeconds: TimeInterval = 10
    /// No attempt passes on the very first look.
    public static let minimumSeconds: TimeInterval = 1.5
    public static let secondsBetweenSamples: TimeInterval = 0.5
    /// An attempt that is started over again and again by changes of the frame ends after this
    /// long. It does not count as a failed attempt.
    public static let longestAttemptSeconds: TimeInterval = 30
    /// When the samples have said for this long that the frame is off, the app tries to put
    /// the frame back, instead of waiting for the attempt to fail.
    public static let correctionAfterSeconds: TimeInterval = 4
    /// After the frame was put back, the marker is set on the new origin once a camera frame
    /// has arrived that is this much younger than the change.
    public static let secondsUntilTheMarkerIsSetAnew: TimeInterval = 0.2
    /// The frame is put back at most this often in one attempt.
    public static let maximumCorrectionsPerAttempt = 2
    /// When there are more, the oldest are dropped.
    public static let maximumSampleCount = 1200
    /// The walk test of the device self test: the same physical spot, aimed at before and
    /// after closing and opening the annotation screen, must come out this close.
    public static let walkTestToleranceMeters = 0.05

    public enum Step: Equatable, Sendable {
        case keepSampling
        case passed
        case failed
    }

    public static func step(result: ScanAlignmentResult, elapsedSeconds: TimeInterval) -> Step {
        if result.verdict == .aligned, elapsedSeconds >= minimumSeconds {
            return .passed
        }
        return elapsedSeconds >= timeLimitSeconds ? .failed : .keepSampling
    }

    /// How an attempt ended. An attempt in which no camera frame had depth could not run: the
    /// check never falls back to anything else, and the user could not have done better.
    public static func outcome(ofAttemptThatEndedWith step: Step, framesWithDepth: Int) -> FrameVerificationOutcome {
        switch step {
        case .passed:
            return .passed
        case .failed, .keepSampling:
            return framesWithDepth > 0 ? .failed : .couldNotRun
        }
    }

    public static func limited(_ samples: [ScanAlignmentSample]) -> [ScanAlignmentSample] {
        Array(samples.suffix(maximumSampleCount))
    }

    /// The expected outcome of the walk test: both positions agree, or the app refused to
    /// place the second one. A second position somewhere else is the failure from the field.
    public static func walkTestPasses(distanceMeters: Double?, secondPlacementWasRefused: Bool) -> Bool {
        if secondPlacementWasRefused {
            return true
        }
        guard let distanceMeters, distanceMeters.isFinite else { return false }
        return distanceMeters < walkTestToleranceMeters
    }
}

public enum FrameVerificationOutcome: String, Equatable, Sendable {
    case passed
    case failed
    /// No camera frame had depth during the attempt.
    case couldNotRun
    /// The session moved on, or the app was interrupted. Nothing can be said.
    case brokenOff

    /// Only what the user could influence counts toward the limit of attempts.
    public var countsAsAttempt: Bool {
        switch self {
        case .passed, .failed:
            return true
        case .couldNotRun, .brokenOff:
            return false
        }
    }
}

/// What the frame of the session was when samples were taken. Samples with different stamps
/// must never be judged together.
public struct FrameStamp: Equatable, Sendable {
    public var scanGeneration: Int
    public var verificationEpoch: Int
    /// `WorldFrameStateMachine.disturbances`.
    public var disturbance: Int

    public init(scanGeneration: Int, verificationEpoch: Int, disturbance: Int) {
        self.scanGeneration = scanGeneration
        self.verificationEpoch = verificationEpoch
        self.disturbance = disturbance
    }
}

/// The samples of one attempt to confirm the position, and its clock.
///
/// When the frame changes during the attempt (the stamp differs), the samples taken so far are
/// thrown away and the attempt starts over with its full time. That is not a failure.
public struct FrameVerificationAttempt: Sendable {
    public private(set) var samples: [ScanAlignmentSample] = []
    public private(set) var stamp: FrameStamp
    /// When the attempt last started over.
    public private(set) var startedAt: TimeInterval
    public let firstStartedAt: TimeInterval
    public private(set) var restarts = 0
    /// Camera frames that had depth since the attempt last started over.
    public private(set) var framesWithDepth = 0
    /// How often the frame was put back during this attempt.
    public private(set) var corrections = 0

    public init(at time: TimeInterval, stamp: FrameStamp) {
        self.stamp = stamp
        startedAt = time
        firstStartedAt = time
    }

    public mutating func add(_ batch: DepthSampleBatch, at time: TimeInterval, stamp current: FrameStamp) {
        if current != stamp {
            samples = []
            framesWithDepth = 0
            stamp = current
            startedAt = time
            restarts += 1
        }
        if batch.hadDepth {
            framesWithDepth += 1
        }
        samples = FrameVerificationRules.limited(samples + batch.samples)
    }

    /// Whether to try now to put the frame back: the samples say the frame is off and have
    /// said so for a while, or the time of the attempt is up. While too little was seen,
    /// looking around more is what helps.
    public func shouldTryCorrection(for result: ScanAlignmentResult, at time: TimeInterval) -> Bool {
        guard corrections < FrameVerificationRules.maximumCorrectionsPerAttempt, result.verdict != .aligned else {
            return false
        }
        let elapsed = time - startedAt
        if elapsed >= FrameVerificationRules.timeLimitSeconds {
            return true
        }
        return result.verdict == .suspect && elapsed >= FrameVerificationRules.correctionAfterSeconds
    }

    /// The frame was put back. Samples from before say nothing about the frame now, and the
    /// check that follows has its full time.
    public mutating func correctionWasApplied(at time: TimeInterval) {
        corrections += 1
        samples = []
        framesWithDepth = 0
        startedAt = time
    }

    /// How the attempt ends at `time` with `result` for its samples, nil while it goes on.
    public func outcome(of result: ScanAlignmentResult, at time: TimeInterval) -> FrameVerificationOutcome? {
        let step = FrameVerificationRules.step(result: result, elapsedSeconds: time - startedAt)
        switch step {
        case .passed, .failed:
            return FrameVerificationRules.outcome(ofAttemptThatEndedWith: step, framesWithDepth: framesWithDepth)
        case .keepSampling:
            return time - firstStartedAt >= FrameVerificationRules.longestAttemptSeconds ? .brokenOff : nil
        }
    }
}
