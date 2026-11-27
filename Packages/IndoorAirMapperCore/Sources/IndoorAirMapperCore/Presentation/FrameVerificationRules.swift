import Foundation
import simd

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
    /// Task 118 follow-up: after asking to look at the wall on the other side, a pass of the frame as it is waits this
    /// long for that wall, then the check carries on as before. Long enough to turn round and look (a turn of half a
    /// circle and the 2 s the pose takes to settle), short enough that placing never feels blocked.
    public static let askForTheOtherWallSeconds: TimeInterval = 6
    /// An attempt that is started over again and again by changes of the frame ends after this
    /// long. It does not count as a failed attempt.
    public static let longestAttemptSeconds: TimeInterval = 30
    /// When the samples have said for this long that the frame is off, the app tries to put
    /// the frame back, instead of waiting for the attempt to fail.
    public static let correctionAfterSeconds: TimeInterval = 4
    /// After the corners lined the room up, the marker is set on the new origin once a camera frame
    /// has arrived that is this much younger than the change. Task 114: a correction no longer sets a new marker
    /// (`FrameMarkerKeeper`).
    public static let secondsUntilTheMarkerIsSetAnew: TimeInterval = 0.2
    /// The frame is put back at most this often in one attempt. A correction that is not
    /// confirmed is taken back, and the attempt ends.
    public static let maximumCorrectionsPerAttempt = 1
    /// After a correction only views count that are turned at least this far from every view
    /// that the estimate used. The same walls again would confirm whatever was fitted to them.
    public static let turnBeforeCheckingACorrectionDegrees: Float = 30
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

    /// A check that ends with small findings only passes (`ScanFindings`): the walls hold the
    /// positions in place, and they agree. Build 79: a floor seen too little is not small here,
    /// since the walls can't show height (`ScanAlignmentRule.needsTheFloor`).
    public static func step(result: ScanAlignmentResult, elapsedSeconds: TimeInterval) -> Step {
        if result.passes, elapsedSeconds >= minimumSeconds {
            return .passed
        }
        return elapsedSeconds >= timeLimitSeconds ? .failed : .keepSampling
    }

    /// How an attempt ended. An attempt in which no camera frame had depth could not run: the
    /// check never falls back to anything else, and the user could not have done better.
    ///
    /// Build 78: a check that saw too little says nothing about the frame either (`evidence`).
    public static func outcome(ofAttemptThatEndedWith step: Step, framesWithDepth: Int, result: ScanAlignmentResult? = nil) -> FrameVerificationOutcome {
        switch step {
        case .passed:
            return .passed
        case .failed, .keepSampling:
            guard framesWithDepth > 0 else { return .couldNotRun }
            return result.map(outcomeOfAFailedCheck) ?? .failed
        }
    }

    /// The lowest top of a seat or a table. Lower than this a level above the floor is no piece of
    /// furniture. From the sizes furniture is made in (a seat is about 0.40 m high), not from a room.
    public static let lowestFurnitureMeters = 0.35
    /// How far under the camera a surface can lie and still be something a person is standing or
    /// sitting at. A floor lies further under an iPad held by someone standing, and that doesn't
    /// change when the frame moves, because the camera moves with it. From the height a person
    /// holds an iPad at, not from a room.
    public static let withinReachMeters = 1.0

    /// What a check that didn't pass has shown. A wrong position that nobody notices is worse than a
    /// closed screen, so a check is a real failure unless it clearly saw too little to say:
    ///
    /// - A floor that moved counts whatever `combined` calls the reason, since walls come first
    ///   there. Only a level high enough to be furniture and within reach of the camera can be a
    ///   desk. Lower than where it was is never furniture: nothing real lies under the floor.
    /// - Upright surfaces that disagree count from two facings on, whether or not they face a wall
    ///   of the room model. Facing walls are two facings, and a turned frame faces no wall at all.
    ///   A monitor up close is one facing, and it lies off the walls whether or not the frame is right.
    ///
    /// All this decides is whether the check uses up an attempt and whether the next one may start
    /// by itself: placing stays closed either way.
    private static func outcomeOfAFailedCheck(_ result: ScanAlignmentResult) -> FrameVerificationOutcome {
        let floorMoved = result.floorMovedSinceTheScan == true || result.reason == .floorHeightChanged
        if floorMoved, !floorMayBeFurniture(result) {
            return .failed
        }
        let facings = max(result.uprightFacingsSeen ?? 0, result.directions.count, result.wallDirectionCount)
        switch result.reason {
        case .wallsDoNotMatch, .floorHeightChanged:
            return facings < 2 ? .sawTooLittleButItDisagrees : .failed
        case .tooFewWallSamples, .tooFewWallDirections, .tooFewFloorSamples:
            return floorMoved ? .sawTooLittleButItDisagrees : .sawTooLittle
        case .floorHeightDoesNotMatch, .noDepthData, .noFloorInModel, nil:
            return .failed
        }
    }

    /// Too high to be a small error, and close under the camera. Unknown counts as no.
    private static func floorMayBeFurniture(_ result: ScanAlignmentResult) -> Bool {
        guard let rise = result.floorChangeSinceScanMeters, let below = result.floorLevelBelowCameraMeters else { return false }
        return rise >= lowestFurnitureMeters && below <= withinReachMeters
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
    /// Build 78: too little of the room was in view to say anything (`FrameVerificationRules`).
    /// Placing stays closed, and the attempt doesn't count.
    case sawTooLittle
    /// The same, but what was in view lies off the room model. It may be a desk, it may be a frame
    /// that's off, so the next check waits for a tap (`PositionCheckAuto`).
    case sawTooLittleButItDisagrees
    /// The session moved on, or the app was interrupted. Nothing can be said.
    case brokenOff
    /// The frame was put back, and the check that followed did not confirm it in its time.
    /// The frame is where it was before the correction.
    case correctionTakenBack

    /// Task 110, fault 2 of review 5: the correction was not confirmed, and the session refused
    /// to take it back (the camera off, the frame being put back onto the marker). It is owed
    /// (`FrameCorrectionLedger`) and taken back as soon as the session allows it; no check
    /// judges the frame meanwhile. Before, this was called `correctionTakenBack`.
    case correctionStillToTakeBack

    /// True when the frame has to go back to where it was before the correction.
    public var undoesTheCorrection: Bool {
        self == .correctionTakenBack || self == .correctionStillToTakeBack
    }

    /// How an attempt that planned `planned` really ended, once the take-back was asked for.
    public static func afterTheTakeBack(of planned: FrameVerificationOutcome, wasTakenBack: Bool) -> FrameVerificationOutcome {
        planned == .correctionTakenBack && !wasTakenBack ? .correctionStillToTakeBack : planned
    }

    /// Only what the user could influence counts toward the limit of attempts.
    public var countsAsAttempt: Bool {
        switch self {
        case .passed, .failed, .correctionTakenBack, .correctionStillToTakeBack:
            return true
        case .couldNotRun, .sawTooLittle, .sawTooLittleButItDisagrees, .brokenOff:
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
///
/// When the frame was put back during the attempt, the correction is a proposal until a check
/// confirms it that has evidence the estimate did not have: the strict rule of the estimate,
/// and only samples from views that are turned away from the views the estimate used. When
/// that check does not pass in its time, the correction is taken back.
public struct FrameVerificationAttempt: Sendable {
    public private(set) var samples: [ScanAlignmentSample] = []
    public private(set) var stamp: FrameStamp
    /// When the attempt last started over.
    public private(set) var startedAt: TimeInterval
    public let firstStartedAt: TimeInterval
    /// What the longest attempt (`longestAttemptSeconds`) counts from: the start, or the last take-back of a come
    /// back's correction, after which the check of the frame as it was has its full time (review of task 110, minor 3).
    public private(set) var longestFrom: TimeInterval
    public private(set) var restarts = 0
    /// Camera frames that had depth since the attempt last started over.
    public private(set) var framesWithDepth = 0
    /// How often the frame was put back during this attempt.
    public private(set) var corrections = 0
    /// The correction that was applied and is not confirmed yet.
    public private(set) var pendingCorrection: FrameCorrection?
    /// The way the camera looked for each sample kept now, in step with `samples` (nil when not
    /// known). Task 110, fault 3: a view whose samples were dropped is no view of the estimate.
    private var sampleViews: [SIMD3<Float>?] = []
    /// The ways the camera looked for the samples of the estimate, in the frame of now.
    private var viewsOfTheEstimate: [SIMD3<Float>] = []
    /// Task 108: the check follows the pose's steady run (`poseSteady(since:at:)`), and when that run began.
    private var followsTheSteadyRun = false
    private var steadyRunBegan: TimeInterval?
    /// Review of task 114, should-fix 2: while a correction waits for its confirmation, when the first sample with a
    /// new view came since the last restart, and how much time restarts have given back so far.
    private var newEvidenceSince: TimeInterval?
    /// How much time restarts have given back to the confirmation of the correction in all, and at the last restart.
    public private(set) var timeGivenBack: TimeInterval = 0
    public private(set) var lastTimeGivenBack: TimeInterval = 0
    /// When the correction of this attempt was applied, nil without one.
    public private(set) var correctionAppliedAt: TimeInterval?
    /// Second review minor 4: when the confirmation last started over (the correction, or a restart that threw its
    /// samples away). A pass needs `minimumSeconds` since then.
    private var confirmationSamplesSince: TimeInterval?
    /// Task 118: the pending correction's own evidence is strong (`ComeBackCorrection.evidence`), so every view counts
    /// for it, and only samples that clearly disagree (`CorrectionVote`) take it back.
    public private(set) var pendingCorrectionIsStrong = false
    /// Task 118: a strong correction whose strict check didn't pass in its time, and that nothing disagreed with: the
    /// check goes on as the check of the corrected frame by the ordinary rule.
    public private(set) var strongCorrectionIsPastItsTime = false
    /// Task 118: a strong correction that was taken back and said the frame is more than 3 cm off. The frame as it was
    /// doesn't pass while samples don't show the correction was wrong (`holdsBackAPass`).
    public private(set) var heldBackBy: FrameCorrection?
    /// Task 118 (the alignment audit's M1): the latest estimate of this check is a strong correction that wasn't applied.
    public private(set) var strongEstimateHoldsBackAPass = false
    /// Task 118 review M2: in a room whose scan frame was never measured, the check estimates once, as in build 100.
    public private(set) var estimatedOnce = false
    /// Task 118 follow-up and its second review (m2, m3): the walls asked for in this check (the ways they face), the one
    /// asked for now, and since when.
    public private(set) var wallsAskedFor: [Double] = []
    public private(set) var wallAskedFor: Double?
    public private(set) var askedForTheOtherWallAt: TimeInterval?
    private var askIsClosed = false
    /// The way the camera looked in the newest batch with a heading.
    public private(set) var latestHeading: SIMD3<Float>?
    /// Where the camera was in the newest batch whose samples say so (third review: the ask's reach).
    public private(set) var latestViewpoint: SIMD3<Float>?

    /// One look's ask: `wallsToSee` are the walls this look's estimate needs (`ComeBackCorrection.wallsToSee`). While the
    /// wall asked for is still needed and its 6 s run, nothing changes. Otherwise the next wall not asked for yet is asked
    /// for, with 6 s of its own (m2: both axes on one wall each). A first ask starts only when `mayStartAnAsk` (m3: at most
    /// once per visit). Returns the wall newly asked for, nil otherwise.
    /// Fourth review m2: `asksLeft` is what the visit has left of its two asks.
    public mutating func considerTheAsk(wallsToSee: [Double], asksLeft: Int, at time: TimeInterval) -> Double? {
        let same = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        func isAmong(_ wall: Double, _ walls: [Double]) -> Bool { walls.contains { RoomModelPlanes.degreesBetween($0, wall) <= same } }
        if let asked = wallAskedFor, waitsForTheOtherWall(at: time), isAmong(asked, wallsToSee) { return nil }
        guard asksLeft > 0, let next = wallsToSee.first(where: { !isAmong($0, wallsAskedFor) }) else {
            // Fourth review m3: the ask leaves the line once its time is over and nothing follows it.
            if !waitsForTheOtherWall(at: time) { askIsClosed = true }
            return nil
        }
        wallsAskedFor.append(next)
        wallAskedFor = next
        askedForTheOtherWallAt = time
        askIsClosed = false
        return next
    }

    /// Fourth review m3: the ask stays on the line past its 6 s until the look's estimate has decided whether another wall
    /// follows (`considerTheAsk`), at most two looks, so the line never flickers between two asks.
    public func showsTheAsk(at time: TimeInterval) -> Bool {
        guard pendingCorrection == nil, !askIsClosed, wallAskedFor != nil, let asked = askedForTheOtherWallAt else { return false }
        return time - asked < FrameVerificationRules.askForTheOtherWallSeconds + 2 * FrameVerificationRules.secondsBetweenSamples
    }

    /// True while the check waits for the wall on the other side (`askForTheOtherWallSeconds`) and nothing was applied.
    public func waitsForTheOtherWall(at time: TimeInterval) -> Bool {
        guard pendingCorrection == nil, let asked = askedForTheOtherWallAt else { return false }
        return time - asked < FrameVerificationRules.askForTheOtherWallSeconds
    }

    public mutating func markEstimatedOnce() {
        estimatedOnce = true
    }

    /// For the "starts over" line while a correction waits: what the confirmation got back, empty otherwise.
    public var restartNote: String {
        guard pendingCorrection != nil, lastTimeGivenBack > 0 else { return "" }
        let locale = Locale(identifier: "en_US_POSIX")
        return String(format: ", the correction's check got %.1f s back (%.1f s in all)", locale: locale, lastTimeGivenBack, timeGivenBack)
    }

    public init(at time: TimeInterval, stamp: FrameStamp) {
        self.stamp = stamp
        startedAt = time
        firstStartedAt = time
        longestFrom = time
    }

    /// Task 80: the check waited for the pose to settle (`PoseSettling`) before it took its
    /// first sample. The wait is not time of the attempt. With samples in hand the clock stays.
    public mutating func waitedToSettle(until time: TimeInterval) {
        guard samples.isEmpty, framesWithDepth == 0 else { return }
        startedAt = time
    }

    /// Task 108: the check samples while the pose settles (`PoseSettling`). Every sample it judges must come from the
    /// steady run it decides in: when the run begins anew (a correction of the origin above the quiet limits, tracking
    /// not normal), the samples so far are thrown away and the time of the attempt counts from the new run. A run that
    /// began before the attempt takes nothing away. While tracking is not normal (`since` nil) no sample counts.
    public mutating func poseSteady(since: TimeInterval?, at time: TimeInterval) {
        defer {
            followsTheSteadyRun = true
            steadyRunBegan = since
        }
        guard !followsTheSteadyRun || since != steadyRunBegan else { return }
        let given = pendingCorrection == nil ? 0 : giveBackTheTimeOfTheEvidence(thrownAwayAt: time)
        if !samples.isEmpty || framesWithDepth > 0 {
            samples = []
            sampleViews = []
            framesWithDepth = 0
            restarts += 1
        }
        // The check of a correction has its time from the correction, plus what its thrown-away evidence covered.
        guard pendingCorrection == nil else {
            startedAt += given
            return
        }
        startedAt = max(startedAt, since ?? time)
    }

    /// Review S4 of task 108: the pose did not settle within `PoseSettling.longestWaitSeconds`, so the check no longer
    /// follows the steady run and samples whatever tracking says, as it did before task 108. When the last look found
    /// tracking not normal, nothing was kept, and the attempt's time counts from now, as after a wait to settle.
    public mutating func stopsFollowingTheSteadyRun(at time: TimeInterval) {
        guard followsTheSteadyRun else { return }
        followsTheSteadyRun = false
        if steadyRunBegan == nil, samples.isEmpty, framesWithDepth == 0, pendingCorrection == nil {
            startedAt = max(startedAt, time)
        }
        steadyRunBegan = nil
    }

    public mutating func add(_ batch: DepthSampleBatch, at time: TimeInterval, stamp current: FrameStamp) {
        // Task 108: nothing counts while tracking is not normal.
        if followsTheSteadyRun, steadyRunBegan == nil { return }
        if current != stamp {
            let given = pendingCorrection == nil ? 0 : giveBackTheTimeOfTheEvidence(thrownAwayAt: time)
            samples = []
            sampleViews = []
            framesWithDepth = 0
            stamp = current
            // The check of a correction has its time from the correction. Task 114 and its review (should-fix 2): a
            // change of the frame that throws away the new evidence it had (ARKit moving its frame, the keeper putting
            // the origin back) gives back the time that evidence covered, from its first sample to now, at most one
            // confirmation's time in all. So the correction isn't taken back only because the frame changed under it,
            // and a frame that keeps changing ends the confirmation at most 20 s after the correction.
            if pendingCorrection == nil {
                startedAt = time
            } else {
                startedAt += given
            }
            restarts += 1
        }
        if batch.hadDepth {
            framesWithDepth += 1
        }
        if let heading = batch.heading { latestHeading = heading }
        if let viewpoint = batch.samples.lazy.compactMap(\.viewpoint).first { latestViewpoint = viewpoint }
        guard isNewEvidence(batch) else { return }
        if pendingCorrection != nil, samples.isEmpty, !batch.samples.isEmpty, newEvidenceSince == nil {
            newEvidenceSince = time
        }
        let heading = batch.heading
        samples = FrameVerificationRules.limited(samples + batch.samples)
        sampleViews = Array((sampleViews + Array(repeating: heading, count: batch.samples.count)).suffix(samples.count))
    }

    /// Review of task 114, should-fix 2: the time the new evidence about to be thrown away covered, from its first
    /// sample to `time`, within what is left of one confirmation's time. Nothing without new evidence.
    private mutating func giveBackTheTimeOfTheEvidence(thrownAwayAt time: TimeInterval) -> TimeInterval {
        defer { newEvidenceSince = nil }
        // A second restart in the same look (the steady run and the stamp) keeps what the first gave back for its line.
        if confirmationSamplesSince != time { lastTimeGivenBack = 0 }
        guard !samples.isEmpty, let since = newEvidenceSince else { return 0 }
        let given = min(max(time - since, 0), max(FrameVerificationRules.timeLimitSeconds - timeGivenBack, 0))
        timeGivenBack += given
        lastTimeGivenBack = given
        confirmationSamplesSince = time
        return given
    }

    /// Before a correction every view counts. After it, only a view that is turned away from
    /// every view of the estimate.
    private func isNewEvidence(_ batch: DepthSampleBatch) -> Bool {
        guard pendingCorrection != nil, !pendingCorrectionIsStrong else { return true }
        guard let heading = batch.heading else { return false }
        let limit = cos(FrameVerificationRules.turnBeforeCheckingACorrectionDegrees * .pi / 180)
        // At the limit itself the view counts, give or take the rounding of the numbers.
        return viewsOfTheEstimate.allSatisfy { simd_dot($0, heading) <= limit + 1e-4 }
    }

    /// The rule for the samples kept now. `scan` is the result of the scan's own check: after a
    /// correction the strict rule is compared with it (task 110, fault 4).
    public func rule(basedOn rule: ScanAlignmentRule, scan: ScanAlignmentResult? = nil) -> ScanAlignmentRule {
        pendingCorrection == nil || strongCorrectionIsPastItsTime ? rule : .afterACorrection(after: scan)
    }

    /// Task 118: the correction the samples are compared with (`ComeBackCorrection.vote`), and whether they are in its
    /// frame: a strong pending correction, or a strong one that was taken back and holds back a pass. Nil otherwise.
    public var correctionToVoteOn: (correction: FrameCorrection, samplesAreInTheCorrectedFrame: Bool)? {
        if let pendingCorrection, pendingCorrectionIsStrong { return (pendingCorrection, true) }
        if let heldBackBy, pendingCorrection == nil { return (heldBackBy, false) }
        return nil
    }

    /// Task 118: true while a pass of the frame as it is is held back: the session refused a strong correction within
    /// the limits (review S3), or a strong correction of more than 3 cm was taken back and the samples since clearly say
    /// it was right. A check whose samples can't tell the two frames apart passes as in build 100 (review S2).
    public func holdsBackAPass(vote: CorrectionVote?) -> Bool {
        guard pendingCorrection == nil else { return false }
        return strongEstimateHoldsBackAPass || (heldBackBy != nil && vote?.verdict == .forTheCorrection)
    }

    /// Task 118 (the alignment audit's M1): what the latest estimate said (`estimateTheOffset`). The frame as it is
    /// passes only when no strong estimate says it is off.
    public mutating func estimateSays(strongAndOff: Bool) {
        strongEstimateHoldsBackAPass = strongAndOff
    }

    /// Task 118: a strong correction whose strict check hasn't passed in its time (10 s and what restarts gave back, or
    /// the longest attempt) is kept only when the samples vote for it (review S1): then the check is the check of the
    /// corrected frame by the ordinary rule, with its full time, as after a take-back. Without that vote it is taken
    /// back (`outcome`). True once, when it goes on.
    public mutating func strongCorrectionGoesOnPastItsTime(at time: TimeInterval, vote: CorrectionVote?) -> Bool {
        guard pendingCorrection != nil, pendingCorrectionIsStrong, !strongCorrectionIsPastItsTime,
              vote?.verdict == .forTheCorrection else { return false }
        let isOver = time - startedAt >= FrameVerificationRules.timeLimitSeconds
            || time - longestFrom >= FrameVerificationRules.longestAttemptSeconds
        guard isOver else { return false }
        strongCorrectionIsPastItsTime = true
        startedAt = time
        longestFrom = time
        return true
    }

    /// What the app needs to see next, for the text on screen. Task 118: while the check waits for the wall on the other
    /// side, the way to it from where the camera looks now (second review S2).
    public func request(for result: ScanAlignmentResult, at time: TimeInterval) -> WorldFrameTexts.Request? {
        if showsTheAsk(at: time), let wallAskedFor { return ComeBackCorrection.wayTo(wallFacing: wallAskedFor, heading: latestHeading) }
        return request(for: result)
    }

    /// Second review M2: the samples were taken in the frame the session is in now. After every wait the check goes on
    /// only when this holds, and it reports a pass with the stamp of its samples.
    public func samplesStillStand(stampNow: FrameStamp) -> Bool {
        stamp == stampNow
    }

    /// What the app needs to see next, for the text on screen.
    public func request(for result: ScanAlignmentResult) -> WorldFrameTexts.Request? {
        if pendingCorrection != nil, samples.isEmpty {
            return .toLookAround
        }
        switch result.reason {
        case .tooFewFloorSamples, .floorHeightDoesNotMatch, .floorHeightChanged, .noFloorInModel:
            return .forTheFloor
        case .tooFewWallDirections, .tooFewWallSamples:
            return .toLookAround
        case .wallsDoNotMatch, .noDepthData, nil:
            return nil
        }
    }

    /// Whether to try now to put the frame back: the samples say the frame is off and have
    /// said so for a while, or the time of the attempt is up. While too little was seen,
    /// looking around more is what helps. Never while the feature is switched off.
    public func shouldTryCorrection(for result: ScanAlignmentResult, at time: TimeInterval, isEnabled: Bool,
                                    poseSettled: Bool = true) -> Bool {
        // Task 108: the frame is never put back while the pose still settles.
        guard isEnabled, poseSettled, corrections < FrameVerificationRules.maximumCorrectionsPerAttempt, !result.passes else {
            return false
        }
        let elapsed = time - startedAt
        if elapsed >= FrameVerificationRules.timeLimitSeconds {
            return true
        }
        return result.verdict == .suspect && elapsed >= FrameVerificationRules.correctionAfterSeconds
    }

    /// The frame was put back. Samples from before say nothing about the frame now, and the
    /// views they were taken from are the ones that do not count as new evidence.
    ///
    /// Task 110, fault 3: only the views of the samples the estimate rested on
    /// (`FrameCorrection.usedSampleIndices`, places in `samples`), not every view since the
    /// attempt began: a person who looked all around the room first had no view left that counted.
    ///
    /// Task 114: `stamp` is the frame after the correction's own move of the origin, so the first samples in it are no
    /// restart (the log said "starts over" right after every correction). Nil keeps the stamp of before.
    ///
    /// Task 118: `keptOnItsOwnEvidence` is true when the correction's own evidence is strong: every view counts for its
    /// check, and only samples that clearly disagree take it back.
    public mutating func correctionWasApplied(
        _ correction: FrameCorrection, at time: TimeInterval, stamp now: FrameStamp? = nil, keptOnItsOwnEvidence: Bool = false
    ) {
        let used = correction.usedSampleIndices.filter { sampleViews.indices.contains($0) }
        let views = used.isEmpty ? sampleViews : used.map { sampleViews[$0] }
        correctionWasApplied(
            correction, estimatedFromViews: Self.distinct(views.compactMap { $0 }), at: time, stamp: now, keptOnItsOwnEvidence: keptOnItsOwnEvidence
        )
    }

    /// The same for a correction estimated from samples the attempt doesn't hold (the come back's
    /// settle, `ComeBackCorrection`): `views` are the ways the camera looked for them, in the frame
    /// of before the correction.
    public mutating func correctionWasApplied(
        _ correction: FrameCorrection, estimatedFromViews views: [SIMD3<Float>], at time: TimeInterval, stamp now: FrameStamp? = nil,
        keptOnItsOwnEvidence: Bool = false
    ) {
        if let now { stamp = now }
        pendingCorrectionIsStrong = keptOnItsOwnEvidence
        strongCorrectionIsPastItsTime = false
        heldBackBy = nil
        strongEstimateHoldsBackAPass = false
        newEvidenceSince = nil
        timeGivenBack = 0
        lastTimeGivenBack = 0
        correctionAppliedAt = time
        confirmationSamplesSince = time
        corrections += 1
        pendingCorrection = correction
        viewsOfTheEstimate = views.map { view in
            let turned = correction.transform * SIMD4<Float>(view, 0)
            let flat = SIMD3<Float>(turned.x, 0, turned.z)
            let length = simd_length(flat)
            return length > 0 ? flat / length : view
        }
        sampleViews = []
        samples = []
        framesWithDepth = 0
        startedAt = time
    }

    /// Task 110: a come back's correction that was not confirmed in its time was taken back, and
    /// the check goes on as the check of the frame as it was, with its full time: its 10 s and the
    /// longest attempt both count from now. No second correction in this attempt.
    ///
    /// Task 118: a strong correction that said the frame is more than 3 cm off holds back a pass of the frame as it was
    /// (`holdsBackAPass`).
    public mutating func correctionWasTakenBack(at time: TimeInterval) {
        if let pendingCorrection, pendingCorrectionIsStrong, ComeBackCorrection.saysTheFrameIsOff(pendingCorrection) {
            heldBackBy = pendingCorrection
        }
        pendingCorrectionIsStrong = false
        strongCorrectionIsPastItsTime = false
        newEvidenceSince = nil
        timeGivenBack = 0
        lastTimeGivenBack = 0
        correctionAppliedAt = nil
        confirmationSamplesSince = nil
        pendingCorrection = nil
        viewsOfTheEstimate = []
        sampleViews = []
        samples = []
        framesWithDepth = 0
        startedAt = time
        longestFrom = time
    }

    /// Views a few degrees apart count once: comparing every new view with every sample's view
    /// would be slow and says nothing more.
    static func distinct(_ views: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let same = cos(Float(1) * .pi / 180)
        var kept: [SIMD3<Float>] = []
        for view in views where !kept.contains(where: { simd_dot($0, view) >= same }) {
            kept.append(view)
        }
        return kept
    }

    /// Whether the correction of this attempt has to be taken back when the attempt ends
    /// this way. Only a check that passed keeps it.
    public func mustUndoCorrection(whenEndingWith outcome: FrameVerificationOutcome) -> Bool {
        pendingCorrection != nil && outcome != .passed
    }

    /// How the attempt ends at `time` with `result` for its samples, nil while it goes on.
    /// Task 108: while the pose still settles (`poseSettled` false) nothing is decided, only the longest attempt ends.
    ///
    /// Task 118: `vote` is what the samples say about `correctionToVoteOn` (`ComeBackCorrection.vote`), nil without one.
    /// A strong pending correction is taken back as soon as the samples clearly disagree, passes by the strict rule on
    /// any view, and past its time (`strongCorrectionGoesOnPastItsTime`) by the ordinary rule. A pass of the frame as
    /// it was waits while `holdsBackAPass`.
    public func outcome(
        of result: ScanAlignmentResult, at time: TimeInterval, poseSettled: Bool = true, vote: CorrectionVote? = nil
    ) -> FrameVerificationOutcome? {
        guard poseSettled else {
            return time - longestFrom >= FrameVerificationRules.longestAttemptSeconds ? .brokenOff : nil
        }
        let elapsed = time - startedAt
        if pendingCorrection != nil {
            // Second review minor 4 (the controller's decision): also 1.5 s since the confirmation last started over.
            let sinceTheLastRestart = time - (confirmationSamplesSince ?? startedAt)
            if pendingCorrectionIsStrong {
                let hasLookedLongEnough = !samples.isEmpty && sinceTheLastRestart >= FrameVerificationRules.minimumSeconds
                if hasLookedLongEnough, vote?.verdict == .againstTheCorrection {
                    return .correctionTakenBack
                }
                if strongCorrectionIsPastItsTime {
                    return ordinaryOutcome(of: result, at: time, elapsed: elapsed)
                }
                if result.verdict == .aligned, hasLookedLongEnough, elapsed >= FrameVerificationRules.minimumSeconds {
                    return .passed
                }
                // Review S1: at its time without a vote for it (which `strongCorrectionGoesOnPastItsTime` keeps), back.
                let isOver = elapsed >= FrameVerificationRules.timeLimitSeconds
                    || time - longestFrom >= FrameVerificationRules.longestAttemptSeconds
                return isOver ? .correctionTakenBack : nil
            }
            if result.verdict == .aligned, !samples.isEmpty, elapsed >= FrameVerificationRules.minimumSeconds,
               sinceTheLastRestart >= FrameVerificationRules.minimumSeconds {
                return .passed
            }
            // Task 114: restarts give back the time of their evidence (at most 10 s), the longest attempt ends it.
            let isOver = elapsed >= FrameVerificationRules.timeLimitSeconds
                || time - longestFrom >= FrameVerificationRules.longestAttemptSeconds
            return isOver ? .correctionTakenBack : nil
        }
        // Task 118 follow-up: a pass waits for the wall on the other side for its few seconds, then goes on as before.
        if waitsForTheOtherWall(at: time), FrameVerificationRules.step(result: result, elapsedSeconds: elapsed) == .passed {
            return time - longestFrom >= FrameVerificationRules.longestAttemptSeconds ? .brokenOff : nil
        }
        if holdsBackAPass(vote: vote), FrameVerificationRules.step(result: result, elapsedSeconds: elapsed) == .passed {
            // Task 118: no pass of the frame as it was; it fails at its time like a check that didn't pass.
            guard elapsed >= FrameVerificationRules.timeLimitSeconds else {
                return time - longestFrom >= FrameVerificationRules.longestAttemptSeconds ? .brokenOff : nil
            }
            return FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: framesWithDepth, result: result)
        }
        return ordinaryOutcome(of: result, at: time, elapsed: elapsed)
    }

    private func ordinaryOutcome(of result: ScanAlignmentResult, at time: TimeInterval, elapsed: TimeInterval) -> FrameVerificationOutcome? {
        let step = FrameVerificationRules.step(result: result, elapsedSeconds: elapsed)
        switch step {
        case .passed, .failed:
            return FrameVerificationRules.outcome(ofAttemptThatEndedWith: step, framesWithDepth: framesWithDepth, result: result)
        case .keepSampling:
            return time - longestFrom >= FrameVerificationRules.longestAttemptSeconds ? .brokenOff : nil
        }
    }
}
