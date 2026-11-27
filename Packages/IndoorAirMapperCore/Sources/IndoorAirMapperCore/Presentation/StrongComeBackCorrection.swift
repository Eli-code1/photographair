import Foundation
import simd

// Task 118: a come back correction whose own evidence is strong is kept without a separate confirming view.
//
// Build 100 on the owner's iPad: the come back measured the saved map 7.7 cm off from 195 wall samples with a median
// residual of 8 mm, but the person stood fairly still, so the view 30 degrees away that task 110 asked for never came.
// The correction was taken back after 10 s, and the ordinary check (median up to 15 cm) passed the frame as it was:
// placing opened with the room 7.7 cm off. Build 99 did the same with 11.1 cm.
//
// The view 30 degrees away guards against an estimate fitted to something that only looks like the walls. When the
// estimate rests on many samples of two directions of walls, fits them to within the depth sensor's noise, and every
// sample of the settle lies on the room once corrected, that risk is small, and the price of the guard (a room
// several centimeters off) is large. So:
//
// - strong evidence (`evidence(of:settleSamples:geometry:scan:)`): the correction is kept unless the next samples
//   clearly disagree (`CorrectionVote`); the check judges the corrected frame on any view;
// - weak evidence: as before, a view 30 degrees away, or the correction is taken back after its time;
// - a strong correction that the samples took back still holds back a pass of the frame as it was while it says that
//   frame is more than 3 cm off, until samples show otherwise (`FrameVerificationAttempt.holdsBackAPass`).

public extension ComeBackCorrection {
    /// The median distance of the matched wall samples from their walls after the correction, at most. The depth
    /// sensor reads a wall 1 to 4 m away to about 1 cm (one standard deviation), and RoomPlan places a flat wall to
    /// about 1 cm; together about 1.4 cm, whose median distance is about 0.95 cm (0.674 of it). A fit that followed
    /// something other than the walls (furniture, the wrong wall, a bent map) leaves several centimeters. 1.5 cm is
    /// half again the median of a right fit and under a third of the strict check's 5 cm. From the noise, not a room.
    static let strongResidualMeters: Float = 0.015
    /// So many matched wall samples at least, and `strongSamplesPerDirection` of each of two directions of walls. The
    /// estimate asks 40 in all; strong asks 40 per direction, so each of the two directions on the floor plan is held
    /// by as much as the whole estimate was. With 1.4 cm of noise, 40 samples put a direction's shift to about 2 mm
    /// (1.4 / the square root of 40), and still to about 7 mm if only one in ten were independent (samples of one
    /// camera frame share its error): well under the 3 cm that matter here. 150 in all leaves room for the samples
    /// that also hold the turn.
    static let strongWallSamples = 150
    static let strongSamplesPerDirection = 40
    static let strongDirections = 2
    /// A strong correction of more than this (shift at the middle of the samples) or `strongOffsetDegrees` (0.6 degrees
    /// turns a point 3 m away, half a room, by 3 cm) says the frame is off by more than a person marks by eye. After a
    /// take-back it holds back a pass of the frame as it was until samples show the frame is right.
    static let strongOffsetMeters: Float = 0.03
    static let strongOffsetDegrees: Float = 0.6

    /// True when `correction` says the frame is off by more than `strongOffsetMeters` or `strongOffsetDegrees`.
    static func saysTheFrameIsOff(_ correction: FrameCorrection) -> Bool {
        correction.movedMeters > strongOffsetMeters || abs(correction.yawDegrees) > strongOffsetDegrees
    }

    /// Whether a come back correction's own evidence is strong enough to keep it without a view 30 degrees away, and
    /// the words for the recorder.
    struct Evidence: Equatable, Sendable {
        public var isStrong: Bool
        /// "evidence=strong (residual 0.008 m, 195 wall samples, 106 and 89 per direction, the settle samples agree in
        /// the corrected frame)" or "evidence=weak (residual 0.021 m over 0.015 m)".
        public var text: String

        public init(isStrong: Bool, text: String) {
            self.isStrong = isStrong
            self.text = text
        }

        /// What the weak evidence lacked, for the take-back line ("residual 0.021 m over 0.015 m").
        var whatItLacked: String {
            guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return text }
            return String(text[text.index(after: open)..<text.index(before: text.endIndex)])
        }
    }

    /// Strong when all of these hold: the residual at most `strongResidualMeters`, at least `strongWallSamples` matched
    /// wall samples, at least `strongDirections` directions of walls with `strongSamplesPerDirection` each, and every
    /// sample of the settle (walls and floor), moved by the correction, passes the rule a confirmation would ask
    /// (`ScanAlignmentRule.afterACorrection(after:)`).
    static func evidence(
        of correction: FrameCorrection, settleSamples: [ScanAlignmentSample], geometry: RoomGeometry, scan: ScanAlignmentResult?
    ) -> Evidence {
        let locale = Locale(identifier: "en_US_POSIX")
        func meters(_ value: Float) -> String { String(format: "%.3f", locale: locale, value) }
        var lacks: [String] = []
        if !(correction.residualMeters <= strongResidualMeters) {
            lacks.append("residual \(meters(correction.residualMeters)) m over \(meters(strongResidualMeters)) m")
        }
        if correction.matchedWallSamples < strongWallSamples {
            lacks.append("\(correction.matchedWallSamples) wall samples under \(strongWallSamples)")
        }
        let held = correction.wallSamplesPerDirection.filter { $0 >= strongSamplesPerDirection }.count
        if held < strongDirections {
            lacks.append("\(held) direction\(held == 1 ? "" : "s") of walls with \(strongSamplesPerDirection) samples or more, "
                + "\(strongDirections) needed (\(perDirection(correction)))")
        }
        let check = ScanAlignmentCheck.evaluate(
            samples: correction.moving(settleSamples), geometry: geometry, rule: .afterACorrection(after: scan)
        )
        let agree = check.verdict == .aligned
        if !agree {
            lacks.append("the settle samples don't agree in the corrected frame (\(check.reason?.rawValue ?? check.verdict.rawValue))")
        }
        guard lacks.isEmpty else { return Evidence(isStrong: false, text: "evidence=weak (" + lacks.joined(separator: "; ") + ")") }
        return Evidence(
            isStrong: true,
            text: "evidence=strong (residual \(meters(correction.residualMeters)) m, \(correction.matchedWallSamples) wall samples, "
                + "\(perDirection(correction)) per direction, the settle samples agree in the corrected frame)"
        )
    }

    private static func perDirection(_ correction: FrameCorrection) -> String {
        let counts = correction.wallSamplesPerDirection
        guard !counts.isEmpty else { return "none known" }
        guard counts.count > 1 else { return "\(counts[0])" }
        return counts.dropLast().map(String.init).joined(separator: ", ") + " and \(counts[counts.count - 1])"
    }

    /// Task 118: with the evidence. A correction with weak evidence is not applied (`weakEvidence`), so nothing waits for
    /// a confirming view (the flow audit's M1). Without evidence (nil), as the decision without it.
    static func decision(
        estimate: FrameCorrectionEstimate, isComeBack: Bool, isEnabled: Bool, correctionsSoFar: Int, evidence: Evidence?
    ) -> Decision {
        let decided = decision(estimate: estimate, isComeBack: isComeBack, isEnabled: isEnabled, correctionsSoFar: correctionsSoFar)
        guard case .apply(let correction) = decided, let evidence, !evidence.isStrong else { return decided }
        return .none(.weakEvidence, detail: sizeText(correction) + " " + evidence.text)
    }

    /// What one look of a check decided (`FrameVerificationAttempt.estimateTheOffset`).
    struct Proposal: Equatable, Sendable {
        public var estimate: FrameCorrectionEstimate
        public var evidence: Evidence?
        public var decision: Decision
        /// "come back correction: applied ... evidence=strong (...)" or "none reason=weakEvidence ...".
        public var recordLine: String
    }

    /// The line when the correction is decided, with its evidence when it was applied.
    static func recordLine(_ decision: Decision, settleSamples: Int, evidence: Evidence?) -> String {
        let line = recordLine(decision, settleSamples: settleSamples)
        guard decision.correction != nil, let evidence else { return line }
        return line + " " + evidence.text
    }

    /// A check passed with a strong correction pending.
    static func keptLine(vote: CorrectionVote?) -> String {
        "come back correction kept on its own evidence: " + (vote?.text ?? "no samples since it to compare")
    }

    /// The samples since a strong correction clearly lie closer to the frame before.
    static func takenBackLine(becauseOf vote: CorrectionVote) -> String {
        "come back correction taken back: " + vote.text + ", so its evidence was wrong; the check goes on as before, with its full time"
    }

    /// The weak correction's take-back for its time, with what its evidence lacked.
    static func takenBackLine(secondsSinceTheCorrection seconds: TimeInterval, givenBack: TimeInterval, evidence: Evidence?) -> String {
        let line = takenBackLine(secondsSinceTheCorrection: seconds, givenBack: givenBack)
        guard let evidence, !evidence.isStrong, let marker = line.range(of: "; the check goes on") else { return line }
        return String(line[..<marker.lowerBound]) + "; its evidence was weak (\(evidence.whatItLacked)), so it needed a view "
            + "\(Int(FrameVerificationRules.turnBeforeCheckingACorrectionDegrees)) degrees away" + String(line[marker.lowerBound...])
    }

    /// A strong correction whose strict check didn't pass in its time, and that nothing disagreed with.
    static func goesOnLine(seconds: TimeInterval) -> String {
        String(format: "come back correction stays: its evidence is strong and nothing in the %.1f s since disagreed; "
            + "the check goes on as the check of the corrected frame by the ordinary rule, with its full time",
            locale: Locale(identifier: "en_US_POSIX"), seconds)
    }

    /// The check of the frame as it was would pass, but a strong correction said it is off.
    static func heldBackLine(_ correction: FrameCorrection) -> String {
        "position check holds back a pass of the frame as it was: a strong correction said it is off by "
            + String(format: "%.3f m and %.2f degrees", locale: Locale(identifier: "en_US_POSIX"), correction.movedMeters, correction.yawDegrees)
            + ", and no samples since show otherwise yet"
    }

    /// The check of a come back correction ended without a pass, so it was taken back.
    static func takenBackLine(endingWith outcome: FrameVerificationOutcome) -> String {
        "come back correction taken back: the check ended \(outcome.rawValue) before it was confirmed"
    }

    /// Which of the two frames, the corrected one or the one before, the samples lie closer to (task 118).
    ///
    /// Every wall sample is put in both frames and measured from the nearest wall of the room model that faces its
    /// way (furniture, doors, windows and openings left out: they may have moved or stand open). It counts when it lies
    /// on a wall (within `voteOnAWallMeters`) in at least one of them, and it tells the two apart when one frame puts it
    /// at least `voteTellingMeters` closer than the other. A wall along the correction can't tell them apart.
    static func vote(
        samples: [ScanAlignmentSample], correction: FrameCorrection, samplesAreInTheCorrectedFrame: Bool, geometry: RoomGeometry
    ) -> CorrectionVote {
        let planes = RoomModelPlanes.planes(of: geometry).filter { !$0.isFurniture && !$0.isOpening }
        let walls = samples.filter { $0.source == .depth && $0.isOnVerticalSurface == true && $0.normal != nil }
        let corrected = samplesAreInTheCorrectedFrame ? walls : correction.moving(walls)
        let before = samplesAreInTheCorrectedFrame ? correction.takingBack(walls) : walls
        func distance(_ sample: ScanAlignmentSample) -> Float {
            guard let normal = sample.normal, let found = RoomModelPlanes.match(
                position: sample.position, normal: normal, planes: planes,
                searchDistance: FrameCorrectionConstants.searchDistanceMeters,
                normalLimitDegrees: ScanAlignmentConstants.parallelNormalLimitDegrees
            ) else { return .infinity }
            return abs(found.distance)
        }
        var vote = CorrectionVote(forIt: 0, againstIt: 0, onAWall: 0)
        for index in walls.indices {
            let inTheCorrected = distance(corrected[index])
            let inTheOneBefore = distance(before[index])
            guard min(inTheCorrected, inTheOneBefore) <= CorrectionVote.onAWallMeters else { continue }
            vote.onAWall += 1
            if inTheOneBefore - inTheCorrected >= CorrectionVote.tellingMeters {
                vote.forIt += 1
            } else if inTheCorrected - inTheOneBefore >= CorrectionVote.tellingMeters {
                vote.againstIt += 1
            }
        }
        return vote
    }
}

/// Task 118: what the samples since a strong come back correction say about it (`ComeBackCorrection.vote`).
public struct CorrectionVote: Equatable, Sendable {
    /// A sample lies on a wall when it is this close to it: the alignment check's own tolerance.
    public static let onAWallMeters: Float = Float(ScanAlignmentConstants.toleranceMeters)
    /// One frame puts a sample this much closer to its wall than the other: twice the depth sensor's noise of about
    /// 1 cm, so noise alone seldom tells.
    public static let tellingMeters: Float = 0.02
    /// So many samples must tell the frames apart: as many as the estimate needs in all
    /// (`FrameCorrectionConstants.minimumMatchedWallSamples`).
    public static let samplesNeeded = FrameCorrectionConstants.minimumMatchedWallSamples
    /// And three in four of them one way, so that a picture on a wall or a skirting board can't swing it.
    public static let clearShare: Float = 0.75

    /// Samples closer to the corrected frame, and closer to the frame before.
    public var forIt: Int
    public var againstIt: Int
    /// Samples on a wall in at least one of the two frames.
    public var onAWall: Int

    public init(forIt: Int, againstIt: Int, onAWall: Int) {
        self.forIt = forIt
        self.againstIt = againstIt
        self.onAWall = onAWall
    }

    public enum Verdict: String, Equatable, Sendable {
        case forTheCorrection, againstTheCorrection, cannotTell
    }

    public var telling: Int { forIt + againstIt }

    public var verdict: Verdict {
        guard telling >= Self.samplesNeeded else { return .cannotTell }
        if Float(forIt) >= Self.clearShare * Float(telling) { return .forTheCorrection }
        if Float(againstIt) >= Self.clearShare * Float(telling) { return .againstTheCorrection }
        return .cannotTell
    }

    /// "the samples since it lie closer to the corrected frame (48 of 48 that tell the two apart, 196 on a wall)".
    public var text: String {
        let counts = "that tell the two apart, \(onAWall) on a wall)"
        switch verdict {
        case .forTheCorrection:
            return "the samples since it lie closer to the corrected frame (\(forIt) of \(telling) " + counts
        case .againstTheCorrection:
            return "the samples since it lie closer to the frame before (\(againstIt) of \(telling) " + counts
        case .cannotTell:
            return "the samples since it can't tell the two frames apart yet (\(forIt) closer to the corrected frame, "
                + "\(againstIt) to the frame before, \(onAWall) on a wall)"
        }
    }
}

public extension FrameCorrectionEstimate {
    /// The correction the estimate proposes, nil when it has none.
    var proposedCorrection: FrameCorrection? {
        if case .correction(let correction) = self { return correction }
        return nil
    }
}

public extension FrameCorrection {
    /// Samples in the frame before the correction, in the numbers of the corrected frame.
    func moving(_ samples: [ScanAlignmentSample]) -> [ScanAlignmentSample] {
        Self.move(samples, by: transform)
    }

    /// Samples in the corrected frame, in the numbers of the frame before.
    func takingBack(_ samples: [ScanAlignmentSample]) -> [ScanAlignmentSample] {
        Self.move(samples, by: transform.inverse)
    }

    private static func move(_ samples: [ScanAlignmentSample], by matrix: simd_float4x4) -> [ScanAlignmentSample] {
        func point(_ p: SIMD3<Float>) -> SIMD3<Float> { simd_make_float3(matrix * SIMD4(p, 1)) }
        return samples.map { sample in
            var moved = sample
            moved.position = point(sample.position)
            moved.normal = sample.normal.map { simd_make_float3(matrix * SIMD4($0, 0)) }
            moved.viewpoint = sample.viewpoint.map(point)
            return moved
        }
    }
}

public extension FrameVerificationAttempt {
    /// Task 118 (the alignment audit's M1 to M3): every look of a check estimates the offset from its samples, once the
    /// pose has settled (with the samples of the steady run) or the check has looked for its shortest time, until the
    /// check has corrected. A strong estimate is applied; a weak one is not, and the check goes on by its ordinary rule.
    /// While a strong estimate says the frame is off and it isn't applied (outside the limits, the session not ready),
    /// the frame as it is doesn't pass (`strongEstimateHoldsBackAPass`). Nil when it is not the time to estimate.
    mutating func estimateTheOffset(
        geometry: RoomGeometry, scan: ScanAlignmentResult?, isEnabled: Bool, poseSettled: Bool, sampledWhileSettling: Bool, at time: TimeInterval
    ) -> ComeBackCorrection.Proposal? {
        guard ComeBackCorrection.correctsTheCheck(isEnabled: isEnabled), pendingCorrection == nil,
              ComeBackCorrection.decidesNow(
                  isComeBack: true, alreadyDecided: corrections >= FrameVerificationRules.maximumCorrectionsPerAttempt,
                  poseSettled: poseSettled, sampledWhileSettling: sampledWhileSettling, secondsOfTheCheck: time - startedAt
              ) else { return nil }
        let estimate = FrameCorrectionEstimator.estimate(samples: samples, geometry: geometry, scan: scan)
        let evidence = estimate.proposedCorrection.map {
            ComeBackCorrection.evidence(of: $0, settleSamples: samples, geometry: geometry, scan: scan)
        }
        let decision = ComeBackCorrection.decision(
            estimate: estimate, isComeBack: true, isEnabled: isEnabled, correctionsSoFar: corrections, evidence: evidence
        )
        estimateSays(strongAndOff: evidence?.isStrong == true)
        return ComeBackCorrection.Proposal(
            estimate: estimate, evidence: evidence, decision: decision,
            recordLine: ComeBackCorrection.recordLine(decision, settleSamples: samples.count, evidence: evidence)
        )
    }
}
