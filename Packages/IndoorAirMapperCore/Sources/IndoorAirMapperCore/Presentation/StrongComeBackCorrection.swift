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
        /// Task 118 follow-up: weak only because axes it moves along by more than 3 cm rest on one wall each: the ways
        /// those walls face (degrees), the larger shift first, which are the ways to the walls on the other side. Empty
        /// otherwise.
        public var wallsToSee: [Double]

        public init(isStrong: Bool, text: String, wallsToSee: [Double] = []) {
            self.isStrong = isStrong
            self.text = text
            self.wallsToSee = wallsToSee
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
        let oneSided = oneSidedAxes(of: correction)
        let otherLacks = lacks
        lacks += oneSided.map(\.line)
        let check = ScanAlignmentCheck.evaluate(
            samples: correction.moving(settleSamples), geometry: geometry, rule: .afterACorrection(after: scan)
        )
        let agree = check.verdict == .aligned
        if !agree {
            lacks.append("the settle samples don't agree in the corrected frame (\(check.reason?.rawValue ?? check.verdict.rawValue))")
        }
        guard lacks.isEmpty else {
            // The follow-up: weak only for one-sided axes, so the person can be asked to look at the other side.
            // Second review M1: a wall the fit sank into is no reason to look across the room.
            let onlyOneSided = otherLacks.isEmpty && agree && !oneSided.isEmpty && oneSided.allSatisfy { $0.line.contains("held by one wall only") }
            return Evidence(isStrong: false, text: "evidence=weak (" + lacks.joined(separator: "; ") + ")",
                            wallsToSee: onlyOneSided ? oneSided.sorted { $0.across > $1.across }.map(\.facing) : [])
        }
        return Evidence(
            isStrong: true,
            text: "evidence=strong (residual \(meters(correction.residualMeters)) m, \(correction.matchedWallSamples) wall samples, "
                + "\(perDirection(correction)) per direction, the settle samples agree in the corrected frame)"
        )
    }

    /// Review M1 of task 118: a flat thing the room model doesn't have (a bookcase, a wardrobe, a whiteboard, a curtain)
    /// in front of one wall fits as well as the wall, so the fit can slide the room by its depth with a residual of a
    /// centimeter. Along every floor-plan axis the correction moves by more than `strongOffsetMeters`, it must be held by
    /// the walls on both sides of the axis (`strongSamplesPerDirection` each), or by samples that lay behind their wall
    /// before it (nothing standing in a room is behind its wall). Otherwise the evidence is weak. What it lacked, empty
    /// when every axis is held.
    static func oneSidedAxes(of correction: FrameCorrection) -> [(facing: Double, across: Double, line: String)] {
        let support = correction.facingSupport
        guard !support.isEmpty else { return [(0, 0, "the walls on each side are not known")] }
        let sameAxis = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        var axes: [[FacingSupport]] = []
        for facing in support {
            if let index = axes.firstIndex(where: { group in
                let apart = RoomModelPlanes.degreesBetween(group[0].degrees, facing.degrees)
                return apart <= sameAxis || apart >= 180 - sameAxis
            }) {
                axes[index].append(facing)
            } else {
                axes.append([facing])
            }
        }
        let locale = Locale(identifier: "en_US_POSIX")
        var lacks: [(facing: Double, across: Double, line: String)] = []
        for axis in axes {
            let radians = axis[0].degrees * .pi / 180
            let across = abs(Double(correction.shift.x) * cos(radians) + Double(correction.shift.z) * sin(radians))
            guard across > Double(strongOffsetMeters) else { continue }
            let held = axis.filter { $0.samples >= strongSamplesPerDirection }
            let bothSides = held.contains { first in
                held.contains { RoomModelPlanes.degreesBetween(first.degrees, $0.degrees) >= 180 - sameAxis }
            }
            // Second review M1: 40 or more samples well behind a fitted wall: the fit sits on something in front of it.
            if let sunk = axis.first(where: { $0.behindAfter >= strongSamplesPerDirection }) {
                lacks.append((sunk.degrees, across, String(
                    format: "%d samples lie more than 5 cm behind the wall facing %d after the fit, so it sits on something in front of the wall",
                    locale: locale, sunk.behindAfter, Int(sunk.degrees.rounded()) % 360
                )))
                continue
            }
            let behind = axis.reduce(0) { $0 + $1.behindBefore }
            guard !bothSides, behind < strongSamplesPerDirection else { continue }
            let heldWall = held.max { $0.samples < $1.samples } ?? axis[0]
            lacks.append((heldWall.degrees, across, String(
                format: "the shift of %.3f m across the wall facing %d is held by one wall only, which furniture in front of it could fake",
                locale: locale, across, Int(heldWall.degrees.rounded()) % 360
            )))
        }
        return lacks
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
        /// True when an applied correction is kept on its own evidence (a measured scan frame and strong evidence); false
        /// when it needs a view 30 degrees away, as in build 100 (a room whose scan frame was never measured).
        public var keptOnItsOwnEvidence: Bool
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

    /// Review S1 of task 118: a strong correction the strict rule never confirmed in its time, without a vote for it.
    static func takenBackLine(notConfirmedIn seconds: TimeInterval, vote: CorrectionVote?) -> String {
        String(format: "come back correction taken back: not confirmed by the strict rule in %.1f s and the samples since don't vote for it",
               locale: Locale(identifier: "en_US_POSIX"), seconds)
            + " (" + (vote?.text ?? "no samples to compare") + "); the check goes on as before, with its full time"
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
        String(format: "come back correction stays: its evidence is strong, the strict rule didn't pass in %.1f s, and the samples vote for it; "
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
        let allPlanes = RoomModelPlanes.planes(of: geometry)
        let planes = allPlanes.filter { !$0.isFurniture && !$0.isOpening }
        let openings = allPlanes.filter(\.isOpening)
        let walls = samples.filter { $0.source == .depth && $0.isOnVerticalSurface == true && $0.normal != nil }
        let corrected = samplesAreInTheCorrectedFrame ? walls : correction.moving(walls)
        let before = samplesAreInTheCorrectedFrame ? correction.takingBack(walls) : walls
        /// The signed distance from the nearest wall facing its way (negative behind it), and that wall's facing. Nil in a
        /// door, a window or an opening, which say nothing about the wall (second review M1).
        func distance(_ sample: ScanAlignmentSample) -> (signed: Float, facing: Double)? {
            guard let normal = sample.normal, let found = RoomModelPlanes.match(
                position: sample.position, normal: normal, planes: planes,
                searchDistance: FrameCorrectionConstants.searchDistanceMeters,
                normalLimitDegrees: ScanAlignmentConstants.parallelNormalLimitDegrees
            ) else { return nil }
            let onThePlane = ScanAlignmentSample(position: sample.position, normal: normal, source: sample.source)
            guard !ScanAlignmentCheck.meetsAnOpening(onThePlane, plane: planes[found.index], facing: found.facing, openings: openings) else { return nil }
            return (found.distance, RoomModelPlanes.facingDegrees(of: found.facing))
        }
        var vote = CorrectionVote(forIt: 0, againstIt: 0, onAWall: 0)
        // Second review S1: a sample votes only when it lies behind its wall in one frame and on it in the other: nothing
        // in a room stands behind a wall, so only the frame can put it there. Furniture in front of a wall in both frames
        // (a radiator, a pinboard, shelves) is no vote. Second review m4: per facing of walls, within the estimate's 15
        // degrees, as the docs say.
        let sameFacing = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        let onTheWall = FrameCorrectionConstants.residualLimitMeters
        var perFacing: [(degrees: Double, forIt: Int, againstIt: Int)] = []
        for index in walls.indices {
            guard let inTheCorrected = distance(corrected[index]), let inTheOneBefore = distance(before[index]) else { continue }
            guard min(abs(inTheCorrected.signed), abs(inTheOneBefore.signed)) <= CorrectionVote.onAWallMeters else { continue }
            vote.onAWall += 1
            let says: Int
            if inTheOneBefore.signed < -CorrectionVote.tellingMeters, abs(inTheCorrected.signed) <= onTheWall {
                says = 1
            } else if inTheCorrected.signed < -CorrectionVote.tellingMeters, abs(inTheOneBefore.signed) <= onTheWall {
                says = -1
            } else {
                continue
            }
            if says > 0 { vote.forIt += 1 } else { vote.againstIt += 1 }
            let facing = inTheCorrected.facing
            if let found = perFacing.firstIndex(where: { RoomModelPlanes.degreesBetween($0.degrees, facing) <= sameFacing }) {
                perFacing[found].forIt += says > 0 ? 1 : 0
                perFacing[found].againstIt += says < 0 ? 1 : 0
            } else {
                perFacing.append((facing, says > 0 ? 1 : 0, says < 0 ? 1 : 0))
            }
        }
        vote.facingsAgainst = perFacing.filter { facing in
            let telling = facing.forIt + facing.againstIt
            return telling >= CorrectionVote.samplesNeeded && Float(facing.againstIt) >= CorrectionVote.clearShare * Float(telling)
        }.map { Int($0.degrees.rounded()) % 360 }.sorted()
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
    /// Review M1: the facings of walls (degrees) whose own telling samples are clearly against the correction.
    public var facingsAgainst: [Int]

    public init(forIt: Int, againstIt: Int, onAWall: Int, facingsAgainst: [Int] = []) {
        self.forIt = forIt
        self.againstIt = againstIt
        self.onAWall = onAWall
        self.facingsAgainst = facingsAgainst
    }

    public enum Verdict: String, Equatable, Sendable {
        case forTheCorrection, againstTheCorrection, cannotTell
    }

    public var telling: Int { forIt + againstIt }

    public var verdict: Verdict {
        if !facingsAgainst.isEmpty { return .againstTheCorrection }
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
            let walls = facingsAgainst.isEmpty ? "" : ", the wall facing \(facingsAgainst.map { "facing \($0)" }.joined(separator: " and ")) clearly"
            return "the samples since it lie closer to the frame before (\(againstIt) of \(telling) " + counts + walls
        case .cannotTell:
            return "the samples since it can't tell the two frames apart yet (\(forIt) closer to the corrected frame, "
                + "\(againstIt) to the frame before, \(onAWall) on a wall)"
        }
    }
}

/// Review M1 of task 118: how a facing of walls held a correction: its samples on the wall after the fit, and how many of
/// them lay behind it before (nothing standing in a room is behind its wall, so those can only be the frame).
public struct FacingSupport: Equatable, Sendable {
    /// The way the wall faces on the floor plan, 0 to 360 degrees.
    public var degrees: Double
    public var samples: Int
    public var behindBefore: Int
    /// Second review M1: samples more than 5 cm behind the wall after the fit (the fit sits on something in front of it).
    public var behindAfter: Int

    public init(degrees: Double, samples: Int, behindBefore: Int, behindAfter: Int = 0) {
        self.degrees = degrees
        self.samples = samples
        self.behindBefore = behindBefore
        self.behindAfter = behindAfter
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

public extension ComeBackCorrection {
    /// One look's proposal from its samples (pure, so the app runs it off the main thread). `scanFrameIsKnown`: the
    /// room's scan frame was measured at the end of its scan; then only strong evidence is applied, and kept on its own.
    /// Otherwise (rooms scanned before task 118) build 100's decision: a small correction skipped when the check passes
    /// without it, anything else applied and needing a view 30 degrees away (review M2).
    static func propose(
        samples: [ScanAlignmentSample], geometry: RoomGeometry, scan: ScanAlignmentResult?, isEnabled: Bool, correctionsSoFar: Int,
        scanFrameIsKnown: Bool, passesWithoutIt: Bool = false
    ) -> Proposal {
        let estimate = FrameCorrectionEstimator.estimate(samples: samples, geometry: geometry, scan: scan)
        let evidence = estimate.proposedCorrection.map { evidence(of: $0, settleSamples: samples, geometry: geometry, scan: scan) }
        guard scanFrameIsKnown else {
            let decision = decision(
                estimate: estimate, isComeBack: true, isEnabled: isEnabled, correctionsSoFar: correctionsSoFar, checkPassesWithoutIt: passesWithoutIt
            )
            return Proposal(
                estimate: estimate, evidence: evidence, decision: decision, keptOnItsOwnEvidence: false,
                recordLine: recordLine(decision, settleSamples: samples.count, evidence: evidence)
                    + " (scan frame not measured, so build 100's rule: kept only after a view 30 degrees away)"
            )
        }
        let decision = decision(estimate: estimate, isComeBack: true, isEnabled: isEnabled, correctionsSoFar: correctionsSoFar, evidence: evidence)
        return Proposal(
            estimate: estimate, evidence: evidence, decision: decision, keptOnItsOwnEvidence: decision.correction != nil,
            recordLine: recordLine(decision, settleSamples: samples.count, evidence: evidence)
        )
    }
}

public extension ComeBackCorrection {
    /// Task 118 follow-up (the coordinator): the corner view, Eli's usual one, leaves the room uncorrected when one axis
    /// rests on one wall. When that is the only weakness, ask once, calmly, to look at the wall on the other side,
    /// named from the way the camera looks (`heading`, on the floor plan). Nil when there is nothing to ask.
    static func askForTheOtherWall(_ proposal: Proposal, heading: SIMD3<Float>?) -> WorldFrameTexts.Request? {
        wallsToSee(proposal).first.map { wayTo(wallFacing: $0, heading: heading) }
    }

    /// The walls to ask for (the ways the one walls face, the larger shift first), empty when there is nothing to ask.
    static func wallsToSee(_ proposal: Proposal) -> [Double] {
        guard case .none(.weakEvidence, _) = proposal.decision else { return [] }
        return proposal.evidence?.wallsToSee ?? []
    }

    /// Second review S2: the way to the wall on the other side from the way the camera looks now, worked out again on
    /// every look; once the camera looks within 45 degrees of it, to hold the iPad on it.
    static func wayTo(wallFacing facing: Double, heading: SIMD3<Float>?) -> WorldFrameTexts.Request {
        guard let heading, simd_length(SIMD2(heading.x, heading.z)) > 0.2 else { return .toSeeTheWallAcross }
        let looking = Double(atan2(heading.z, heading.x)) * 180 / .pi
        var turn = (facing - looking).truncatingRemainder(dividingBy: 360)
        if turn > 180 { turn -= 360 }
        if turn <= -180 { turn += 360 }
        // On the floor plan (x, z) with y up, the right of a heading at angle a is at a + 90 degrees.
        switch abs(turn) {
        case ..<45: return .toHoldOnThatWall
        case 135...: return .toSeeTheWallBehind
        default: return turn > 0 ? .toSeeTheWallOnTheRight : .toSeeTheWallOnTheLeft
        }
    }
}

public extension FrameVerificationAttempt {
    /// Task 118 (the alignment audit's M1 to M3, its review's M2 and S4): whether this look estimates. In a room whose scan
    /// frame was measured, every look of every check, once the pose has settled (with the samples of the steady run) or
    /// the check has looked for its shortest time, until the check has corrected. Otherwise build 100's rule: once, in a
    /// come back's check before the visit's first pass.
    mutating func estimatesNow(
        isEnabled: Bool, scanFrameIsKnown: Bool, isComeBackCheck: Bool, poseSettled: Bool, sampledWhileSettling: Bool, at time: TimeInterval
    ) -> Bool {
        guard ComeBackCorrection.correctsTheCheck(isEnabled: isEnabled, scanFrameIsKnown: scanFrameIsKnown, isComeBackCheck: isComeBackCheck),
              pendingCorrection == nil,
              ComeBackCorrection.decidesNow(
                  isComeBack: true,
                  alreadyDecided: corrections >= FrameVerificationRules.maximumCorrectionsPerAttempt || (!scanFrameIsKnown && estimatedOnce),
                  poseSettled: poseSettled, sampledWhileSettling: sampledWhileSettling, secondsOfTheCheck: time - startedAt
              ) else { return false }
        // Second review m1: a room scanned before this build marks its one estimate done only once it was used
        // (`markEstimatedOnce`, after the frame was found unchanged).
        // Review S3: only a refusal of the session holds a pass back; the app says so after it asked (`estimateSays`).
        estimateSays(strongAndOff: false)
        return true
    }

    /// `estimatesNow` and `ComeBackCorrection.propose` in one call, for the tests' copy of the gate.
    mutating func estimateTheOffset(
        geometry: RoomGeometry, scan: ScanAlignmentResult?, isEnabled: Bool, poseSettled: Bool, sampledWhileSettling: Bool, at time: TimeInterval,
        scanFrameIsKnown: Bool = true, isComeBackCheck: Bool = true, passesWithoutIt: Bool = false
    ) -> ComeBackCorrection.Proposal? {
        guard estimatesNow(
            isEnabled: isEnabled, scanFrameIsKnown: scanFrameIsKnown, isComeBackCheck: isComeBackCheck, poseSettled: poseSettled,
            sampledWhileSettling: sampledWhileSettling, at: time
        ) else { return nil }
        if !scanFrameIsKnown { markEstimatedOnce() }
        return ComeBackCorrection.propose(
            samples: samples, geometry: geometry, scan: scan, isEnabled: isEnabled, correctionsSoFar: corrections,
            scanFrameIsKnown: scanFrameIsKnown, passesWithoutIt: passesWithoutIt
        )
    }
}
