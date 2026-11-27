import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 118: a come back correction whose own evidence is strong is kept without a separate confirming view.
///
/// Found on the owner's iPad (build 100, flight log of 2026-11-27, 06:58:25 to 06:58:38): the come back measured the
/// saved map 7.7 cm off ("applied shift=0.077 m ... wallSamples=195 residual=0.008 m settleSamples=412"), but the
/// person stood fairly still, so no view 30 degrees away came, the correction was taken back after 10.1 s, and the
/// ordinary check (median up to 15 cm) passed the frame as it was. Placing opened with the room 7.7 cm off. Build 99
/// (2026-11-26, 21:38:43.882) took back an 11.1 cm correction the same way (residual 0.013 m, 195 wall samples).
///
/// The room here is made up (5 by 3.5 m, `MadeUpRooms.rectangle`), and so is the noise; only the logs' offsets, sample
/// counts and times are replayed. Nothing is tuned to the owner's rooms.
final class StrongComeBackCorrectionTests: XCTestCase {
    // MARK: - A made-up room, a person who stands still, and a depth sensor with noise

    /// SplitMix64, so that every run draws the same noise.
    private struct Noise {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }

        mutating func uniform(_ low: Float, _ high: Float) -> Float {
            low + (high - low) * Float(next() >> 40) / Float(1 << 24)
        }

        mutating func normal(_ sigma: Float) -> Float {
            let a = max(uniform(0, 1), 1e-7)
            let b = uniform(0, 1)
            return sigma * (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
        }
    }

    private let room = MadeUpRooms.rectangle()
    private let rule = ScanAlignmentRule.forThePositionCheck(after: nil)
    private let up = SIMD3<Float>(0, 1, 0)
    /// The person stands near the middle of the room and looks at its far corner, as in the logs: two walls (the logs'
    /// "facing=78" and "facing=168") and the floor in front of them.
    private let lookingAtTheCorner = simd_normalize(SIMD3<Float>(2.0, -0.6, 1.6))

    /// One look of the depth sensor at the corner, in the numbers of the scan: about 49 samples on the two walls and 50
    /// on the floor, each off its surface by the sensor's noise.
    private func look(_ noise: inout Noise, sigma: Float, onTheSideWall: Int = 25, onTheEndWall: Int = 24, onTheFloor: Int = 50,
                      sideWallOnly: Bool = false) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        // The wall at x = 5, facing into the room (-x).
        for _ in 0..<onTheSideWall {
            let position = SIMD3<Float>(5 + noise.normal(sigma), noise.uniform(0.4, 2.2), noise.uniform(1.6, 3.2))
            samples.append(ScanAlignmentSample(position: position, normal: SIMD3(-1, 0, 0), source: .depth))
        }
        // The wall at z = 3.5, facing into the room (-z).
        for _ in 0..<(sideWallOnly ? 0 : onTheEndWall) {
            let position = SIMD3<Float>(noise.uniform(3.0, 4.7), noise.uniform(0.4, 2.2), 3.5 + noise.normal(sigma))
            samples.append(ScanAlignmentSample(position: position, normal: SIMD3(0, 0, -1), source: .depth))
        }
        for _ in 0..<onTheFloor {
            let position = SIMD3<Float>(noise.uniform(2.6, 4.6), noise.normal(sigma), noise.uniform(1.4, 3.1))
            samples.append(ScanAlignmentSample(position: position, normal: up, source: .depth))
        }
        return samples
    }

    /// The correction a log line describes: a turn about the middle of what was seen, and the shift at that middle
    /// ("shift=0.077 m (x=0.076 y=-0.005 z=-0.014) turn=-0.07 degrees").
    private func offsetOfTheLog(shift: SIMD3<Float>, turnDegrees: Float) -> simd_float4x4 {
        let middle = SIMD3<Float>(4.0, 0.7, 2.6)
        // p -> turn(p - middle) + middle + shift
        var result = simd_float4x4(simd_quatf(angle: turnDegrees * .pi / 180, axis: up))
        result.columns.3 = SIMD4(middle + shift - simd_make_float3(result * SIMD4(middle, 0)), 1)
        return result
    }

    private func moved(_ samples: [ScanAlignmentSample], by matrix: simd_float4x4) -> [ScanAlignmentSample] {
        samples.map { sample in
            let position = matrix * SIMD4(sample.position, 1)
            let normal = sample.normal.map { simd_make_float3(matrix * SIMD4($0, 0)) }
            return ScanAlignmentSample(position: simd_make_float3(position), normal: normal, source: sample.source)
        }
    }

    private func batch(_ samples: [ScanAlignmentSample]) -> DepthSampleBatch {
        DepthSampleBatch(status: .sampled, samples: samples, cameraForward: lookingAtTheCorner)
    }

    private let before = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 4)
    private let afterTheCorrection = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 5)
    private let afterTheTakeBack = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 6)

    /// What the gate does on every look (`ScanAlignmentGate.verifyFrame`), with the session of a come back whose saved
    /// map is off by `offset` (the inverse of the correction the log measured). The person stands still the whole time.
    private struct ComeBackReplay {
        let geometry: RoomGeometry
        let rule: ScanAlignmentRule
        /// From the numbers of the scan to the numbers the session reports now.
        var sessionFromScan: simd_float4x4
        var attempt: FrameVerificationAttempt
        var decided = false
        var correction: FrameCorrection?
        var evidence: ComeBackCorrection.Evidence?
        var lines: [String] = []
        var passedAt: TimeInterval?
        var takenBackAt: TimeInterval?
        var lastVote: CorrectionVote?
    }

    private func replay(
        offset: simd_float4x4, sigma: Float, checkBegan: TimeInterval, settled settledAt: TimeInterval, steadySince: TimeInterval,
        until end: TimeInterval, seed: UInt64, lookAfterTheCorrection: ((inout Noise) -> [ScanAlignmentSample])? = nil
    ) -> ComeBackReplay {
        var noise = Noise(state: seed)
        var run = ComeBackReplay(
            geometry: room, rule: rule, sessionFromScan: offset.inverse,
            attempt: FrameVerificationAttempt(at: checkBegan, stamp: before)
        )
        var stamp = before
        var steady = steadySince
        var settledAgainAt = settledAt
        // The gate looks every 0.5 s; one of its looks is the moment the pose settled (the log's "pose settled" line).
        let step = FrameVerificationRules.secondsBetweenSamples
        var time = settledAt - ((settledAt - checkBegan) / step).rounded(.down) * step
        while time <= end, run.passedAt == nil {
            let settled = time >= settledAgainAt
            run.attempt.poseSteady(since: steady, at: time)
            let truth = run.correction != nil ? (lookAfterTheCorrection?(&noise) ?? look(&noise, sigma: sigma)) : look(&noise, sigma: sigma)
            run.attempt.add(batch(moved(truth, by: run.sessionFromScan)), at: time, stamp: stamp)
            if run.attempt.strongCorrectionGoesOnPastItsTime(at: time) {
                run.lines.append("goes on past its time")
            }
            let result = ScanAlignmentCheck.evaluate(samples: run.attempt.samples, geometry: room, rule: run.attempt.rule(basedOn: rule))
            if ComeBackCorrection.decidesNow(
                isComeBack: true, alreadyDecided: run.decided, poseSettled: settled, sampledWhileSettling: true,
                secondsOfTheCheck: time - run.attempt.startedAt
            ) {
                run.decided = true
                let passesNow = ComeBackCorrection.checkPassesNow(result, secondsOfTheCheck: time - run.attempt.startedAt)
                let estimate = FrameCorrectionEstimator.estimate(samples: run.attempt.samples, geometry: room)
                let evidence = estimate.proposedCorrection.map {
                    ComeBackCorrection.evidence(of: $0, settleSamples: run.attempt.samples, geometry: room, scan: nil)
                }
                let decision = ComeBackCorrection.decision(
                    estimate: estimate, isComeBack: true, isEnabled: true, correctionsSoFar: run.attempt.corrections,
                    checkPassesWithoutIt: passesNow, evidence: evidence
                )
                run.lines.append(ComeBackCorrection.recordLine(decision, settleSamples: run.attempt.samples.count, evidence: evidence))
                if let applied = decision.correction {
                    // The session moves its origin (`WorldOriginChange.applying`): from now on it reports corrected numbers.
                    run.sessionFromScan = applied.transform * run.sessionFromScan
                    run.correction = applied
                    run.evidence = evidence
                    stamp = afterTheCorrection
                    run.attempt.correctionWasApplied(applied, at: time, stamp: stamp, keptOnItsOwnEvidence: evidence?.isStrong ?? false)
                    // The app's own move of the origin begins a new steady run of the pose (2 s), and the depth samples
                    // wait 0.2 s after it (`AppOriginMove`); the gate looks again 0.5 s later.
                    steady = time
                    settledAgainAt = time + PoseSettling.settleSeconds
                    time += step
                    continue
                }
            }
            let vote = run.attempt.correctionToVoteOn.map {
                ComeBackCorrection.vote(
                    samples: run.attempt.samples, correction: $0.correction, samplesAreInTheCorrectedFrame: $0.samplesAreInTheCorrectedFrame,
                    geometry: room
                )
            }
            run.lastVote = vote ?? run.lastVote
            if let outcome = run.attempt.outcome(of: result, at: time, poseSettled: settled, vote: vote) {
                switch outcome {
                case .passed:
                    run.passedAt = time
                case .correctionTakenBack:
                    let pending = run.attempt.pendingCorrection!
                    run.sessionFromScan = pending.transform.inverse * run.sessionFromScan
                    run.takenBackAt = time
                    run.lines.append(vote.map { ComeBackCorrection.takenBackLine(becauseOf: $0) } ?? "taken back")
                    run.attempt.correctionWasTakenBack(at: time)
                    stamp = afterTheTakeBack
                    steady = time
                    settledAgainAt = time + PoseSettling.settleSeconds
                default:
                    run.lines.append("ended \(outcome.rawValue)")
                    return run
                }
            }
            time += step
        }
        return run
    }

    /// Where a point of the room ends up in the numbers the session reports, against where the scan has it.
    private func offMeters(_ run: ComeBackReplay) -> Float {
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(5, 0, 3.5), SIMD3(2.5, 1, 1.75), SIMD3(4.2, 0.9, 3.1)]
        return points.map { simd_distance(simd_make_float3(run.sessionFromScan * SIMD4($0, 1)), $0) }.max() ?? .infinity
    }

    // MARK: - The two logs, replayed

    /// Build 100: the check began at 25.057, sampled while the pose settled, settled at 26.578 (steady for 2.0 s).
    func testBuild100TheStrongCorrectionOf7CentimetersIsKeptAndPlacingOpensAbout2SecondsAfterTheSettle() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100)

        let correction = try XCTUnwrap(run.correction, "the come back measured the map's offset")
        XCTAssertEqual(correction.movedMeters, 0.077, accuracy: 0.008)
        XCTAssertEqual(correction.residualMeters, 0.008, accuracy: 0.003)
        XCTAssertGreaterThanOrEqual(correction.matchedWallSamples, 150)
        XCTAssertEqual(run.evidence?.isStrong, true, run.lines.joined(separator: "\n"))
        XCTAssertTrue(run.lines.first?.contains("evidence=strong") == true, run.lines.joined(separator: "\n"))

        // Kept: the check passes on the next samples of the same view, and the room is where the scan has it.
        let passedAt = try XCTUnwrap(run.passedAt, run.lines.joined(separator: "\n"))
        XCTAssertNil(run.takenBackAt)
        XCTAssertNotNil(run.attempt.pendingCorrection, "the check passes with the correction pending, so it is confirmed")
        XCTAssertGreaterThanOrEqual(passedAt - 26.578, FrameVerificationRules.minimumSeconds)
        XCTAssertLessThanOrEqual(passedAt - 26.578, 2.6, "placing opens about 2 s after the settle (build 100: 12.1 s)")
        XCTAssertLessThan(offMeters(run), 0.015, "build 100 opened placing with the room 7.7 cm off")
        XCTAssertEqual(run.lastVote?.verdict, .forTheCorrection)
    }

    /// Build 99: the check began at 41.847, settled at 43.881 (steady for 2.3 s), corrected at 43.882 by 11.1 cm and
    /// -0.94 degrees (residual 0.013 m, 195 wall samples). ARKit dropped the corrected origin only at 48.808.
    func testBuild99TheStrongCorrectionOf11CentimetersIsKept() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.080, -0.032, 0.071), turnDegrees: -0.94)
        let run = replay(offset: offset, sigma: 0.0193, checkBegan: 41.847, settled: 43.881, steadySince: 41.581, until: 60, seed: 99)

        let correction = try XCTUnwrap(run.correction)
        XCTAssertEqual(correction.movedMeters, 0.111, accuracy: 0.01)
        XCTAssertEqual(correction.yawDegrees, -0.94, accuracy: 0.2)
        XCTAssertEqual(correction.residualMeters, 0.013, accuracy: 0.002)
        XCTAssertEqual(run.evidence?.isStrong, true, run.lines.joined(separator: "\n"))
        let passedAt = try XCTUnwrap(run.passedAt, run.lines.joined(separator: "\n"))
        XCTAssertNil(run.takenBackAt)
        XCTAssertLessThan(passedAt, 48.808, "kept before ARKit's own move of its frame")
        XCTAssertLessThan(offMeters(run), 0.02)
    }

    /// The same visit with noisier walls (residual about 2 cm): the evidence is weak, so as before it needs a view 30
    /// degrees away, and a person who stands still sees it taken back after 10 s.
    func testWeakEvidenceStillNeedsANewView() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.03, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 40, seed: 7)
        let correction = try XCTUnwrap(run.correction, run.lines.joined(separator: "\n"))
        XCTAssertGreaterThan(correction.residualMeters, ComeBackCorrection.strongResidualMeters)
        XCTAssertEqual(run.evidence?.isStrong, false)
        XCTAssertTrue(run.lines.first?.contains("evidence=weak (residual") == true, run.lines.joined(separator: "\n"))
        let takenBack = try XCTUnwrap(run.takenBackAt)
        XCTAssertEqual(takenBack - 26.578, FrameVerificationRules.timeLimitSeconds, accuracy: 0.6)
    }

    /// A strong correction that the next samples clearly disagree with is taken back at once, and the recorder says why.
    func testAStrongCorrectionTheNextSamplesDisagreeWithIsTakenBack() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        // After the correction the session's map jumps back by the correction (as if the map had been right and the
        // settle had seen something else): what the camera sees lies on the walls in the frame before.
        var noise = Noise(state: 5)
        var run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 26.6, seed: 100)
        let correction = try XCTUnwrap(run.correction)
        XCTAssertTrue(run.attempt.pendingCorrectionIsStrong)
        // Samples in the corrected numbers that lie on the walls only when taken back.
        var time = 27.08
        var outcome: FrameVerificationOutcome?
        var vote: CorrectionVote?
        while outcome == nil, time < 40 {
            let seen = moved(look(&noise, sigma: 0.012), by: correction.transform)
            run.attempt.poseSteady(since: 26.578, at: time)
            run.attempt.add(batch(seen), at: time, stamp: afterTheCorrection)
            let result = ScanAlignmentCheck.evaluate(samples: run.attempt.samples, geometry: room, rule: run.attempt.rule(basedOn: rule))
            vote = ComeBackCorrection.vote(samples: run.attempt.samples, correction: correction, samplesAreInTheCorrectedFrame: true, geometry: room)
            outcome = run.attempt.outcome(of: result, at: time, poseSettled: time >= 28.578, vote: vote)
            time += 0.5
        }
        XCTAssertEqual(outcome, .correctionTakenBack)
        XCTAssertLessThan(time, 30, "at once, not after the confirmation's 10 s")
        let line = ComeBackCorrection.takenBackLine(becauseOf: try XCTUnwrap(vote))
        XCTAssertTrue(line.hasPrefix("come back correction taken back: the samples since it lie closer to the frame before"), line)
    }

    // MARK: - After a strong correction was taken back

    private func strongCorrection(alongX meters: Float) -> FrameCorrection {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(meters, 0, 0, 1)
        return FrameCorrection(
            transform: transform, yawDegrees: 0, shift: SIMD3(meters, 0, 0), matchedWallSamples: 200, residualMeters: 0.008,
            shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100]
        )
    }

    /// The brief: never pass the frame as it was while a strong correction says it is more than 3 cm off, unless the
    /// samples show otherwise. Walls along the correction can't tell the two frames apart.
    func testTheFrameAsItWasDoesNotPassWhileAStrongCorrectionSaysItIsOff() {
        let correction = strongCorrection(alongX: 0.077)
        var attempt = FrameVerificationAttempt(at: 0, stamp: before)
        attempt.correctionWasApplied(correction, estimatedFromViews: [], at: 1, stamp: afterTheCorrection, keptOnItsOwnEvidence: true)
        attempt.correctionWasTakenBack(at: 2)
        XCTAssertEqual(attempt.heldBackBy, correction)
        XCTAssertFalse(attempt.pendingCorrectionIsStrong)

        // In the frame as it is (the frame before): 120 samples on the walls along x, 10 on the wall across it.
        var noise = Noise(state: 3)
        var samples: [ScanAlignmentSample] = []
        for _ in 0..<60 {
            samples.append(ScanAlignmentSample(position: SIMD3(noise.uniform(0.5, 4.5), noise.uniform(0.4, 2.2), 3.5 + noise.normal(0.008)), normal: SIMD3(0, 0, -1), source: .depth))
            samples.append(ScanAlignmentSample(position: SIMD3(noise.uniform(0.5, 4.5), noise.uniform(0.4, 2.2), noise.normal(0.008)), normal: SIMD3(0, 0, 1), source: .depth))
        }
        for _ in 0..<10 {
            samples.append(ScanAlignmentSample(position: SIMD3(5 + noise.normal(0.008), noise.uniform(0.4, 2.2), noise.uniform(0.5, 3)), normal: SIMD3(-1, 0, 0), source: .depth))
        }
        for _ in 0..<60 {
            samples.append(ScanAlignmentSample(position: SIMD3(noise.uniform(1, 4), noise.normal(0.008), noise.uniform(0.5, 3)), normal: up, source: .depth))
        }
        attempt.add(batch(samples), at: 3, stamp: afterTheTakeBack)
        let result = ScanAlignmentCheck.evaluate(samples: attempt.samples, geometry: room, rule: attempt.rule(basedOn: rule))
        XCTAssertTrue(result.passes, "the ordinary rule alone would pass it")
        let vote = ComeBackCorrection.vote(samples: attempt.samples, correction: correction, samplesAreInTheCorrectedFrame: false, geometry: room)
        XCTAssertEqual(vote.verdict, .cannotTell)
        XCTAssertTrue(attempt.holdsBackAPass(vote: vote))
        XCTAssertNil(attempt.outcome(of: result, at: 5, vote: vote))
        XCTAssertEqual(attempt.outcome(of: result, at: 3 + FrameVerificationRules.timeLimitSeconds, vote: vote), .failed, "10 s from its first samples")

        // Samples on the wall across the correction, on it in the frame as it is: they show the correction was wrong.
        var more: [ScanAlignmentSample] = []
        for _ in 0..<60 {
            more.append(ScanAlignmentSample(position: SIMD3(5 + noise.normal(0.008), noise.uniform(0.4, 2.2), noise.uniform(0.5, 3)), normal: SIMD3(-1, 0, 0), source: .depth))
        }
        attempt.add(batch(more), at: 3.5, stamp: afterTheTakeBack)
        let now = ScanAlignmentCheck.evaluate(samples: attempt.samples, geometry: room, rule: attempt.rule(basedOn: rule))
        let shown = ComeBackCorrection.vote(samples: attempt.samples, correction: correction, samplesAreInTheCorrectedFrame: false, geometry: room)
        XCTAssertEqual(shown.verdict, .againstTheCorrection)
        XCTAssertFalse(attempt.holdsBackAPass(vote: shown))
        XCTAssertEqual(attempt.outcome(of: now, at: 5, vote: shown), .passed)
    }

    func testASmallOrWeakCorrectionHoldsNothingBack() {
        var attempt = FrameVerificationAttempt(at: 0, stamp: before)
        attempt.correctionWasApplied(strongCorrection(alongX: 0.025), estimatedFromViews: [], at: 1, stamp: afterTheCorrection, keptOnItsOwnEvidence: true)
        attempt.correctionWasTakenBack(at: 2)
        XCTAssertNil(attempt.heldBackBy, "2.5 cm is within the 3 cm")

        var weak = FrameVerificationAttempt(at: 0, stamp: before)
        weak.correctionWasApplied(strongCorrection(alongX: 0.077), estimatedFromViews: [], at: 1, stamp: afterTheCorrection)
        weak.correctionWasTakenBack(at: 2)
        XCTAssertNil(weak.heldBackBy, "weak evidence holds nothing back")
        XCTAssertNil(weak.correctionToVoteOn)
    }

    // MARK: - What strong evidence is

    private func settleSamples(of correction: FrameCorrection, sigma: Float = 0.012) -> [ScanAlignmentSample] {
        var noise = Noise(state: 11)
        var samples: [ScanAlignmentSample] = []
        for _ in 0..<4 { samples += look(&noise, sigma: sigma) }
        return moved(samples, by: correction.transform.inverse)
    }

    func testStrongEvidenceNeedsAllOfIt() {
        let good = strongCorrection(alongX: 0.077)
        XCTAssertTrue(ComeBackCorrection.evidence(of: good, settleSamples: settleSamples(of: good), geometry: room, scan: nil).isStrong)

        var noisy = good
        noisy.residualMeters = 0.016
        let residual = ComeBackCorrection.evidence(of: noisy, settleSamples: settleSamples(of: good), geometry: room, scan: nil)
        XCTAssertFalse(residual.isStrong)
        XCTAssertTrue(residual.text.contains("residual 0.016 m over 0.015 m"), residual.text)

        var few = good
        few.matchedWallSamples = 149
        XCTAssertFalse(ComeBackCorrection.evidence(of: few, settleSamples: settleSamples(of: good), geometry: room, scan: nil).isStrong)

        var oneWay = good
        oneWay.wallSamplesPerDirection = [170, 30]
        let direction = ComeBackCorrection.evidence(of: oneWay, settleSamples: settleSamples(of: good), geometry: room, scan: nil)
        XCTAssertFalse(direction.isStrong)
        XCTAssertTrue(direction.text.contains("direction"), direction.text)

        // The settle samples must lie on the room once corrected: here the correction is 5 cm short of what they show.
        let short = strongCorrection(alongX: 0.027)
        let disagree = ComeBackCorrection.evidence(of: short, settleSamples: settleSamples(of: good), geometry: room, scan: nil)
        XCTAssertFalse(disagree.isStrong)
        XCTAssertTrue(disagree.text.contains("settle samples"), disagree.text)
    }

    func testTheLimitsOfStrongEvidence() {
        XCTAssertEqual(ComeBackCorrection.strongResidualMeters, 0.015)
        XCTAssertEqual(ComeBackCorrection.strongWallSamples, 150)
        XCTAssertEqual(ComeBackCorrection.strongSamplesPerDirection, 40)
        XCTAssertEqual(ComeBackCorrection.strongOffsetMeters, 0.03)
    }

    func testTheEstimateNamesItsWallSamplesPerDirection() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        var noise = Noise(state: 1)
        var samples: [ScanAlignmentSample] = []
        for _ in 0..<4 { samples += look(&noise, sigma: 0.012) }
        let estimate = FrameCorrectionEstimator.estimate(samples: moved(samples, by: offset.inverse), geometry: room)
        let correction = try XCTUnwrap(estimate.proposedCorrection)
        XCTAssertEqual(correction.wallSamplesPerDirection.count, 2)
        XCTAssertEqual(correction.wallSamplesPerDirection.reduce(0, +), correction.matchedWallSamples)
        XCTAssertGreaterThanOrEqual(correction.wallSamplesPerDirection.min() ?? 0, 90)
    }

    // MARK: - The decision

    private func decision(_ correction: FrameCorrection, passes: Bool, strong: Bool) -> ComeBackCorrection.Decision {
        let evidence = ComeBackCorrection.Evidence(isStrong: strong, text: strong ? "evidence=strong" : "evidence=weak")
        return ComeBackCorrection.decision(
            estimate: .correction(correction), isComeBack: true, isEnabled: true, correctionsSoFar: 0, checkPassesWithoutIt: passes,
            evidence: evidence
        )
    }

    /// A strong correction costs no wait for a turn, so above 3 cm it is applied even when the check would pass without
    /// it. Weak ones are skipped as before (at most 5 cm and 1 degree).
    func testAStrongCorrectionOver3CentimetersIsAppliedEvenWhenTheCheckWouldPassWithoutIt() {
        let four = strongCorrection(alongX: 0.04)
        XCTAssertEqual(decision(four, passes: true, strong: true), .apply(four))
        XCTAssertEqual(decision(four, passes: true, strong: false), .none(.passesWithoutIt, detail: ComeBackCorrection.sizeText(four)))
        let two = strongCorrection(alongX: 0.025)
        XCTAssertEqual(decision(two, passes: true, strong: true), .none(.passesWithoutIt, detail: ComeBackCorrection.sizeText(two)))
        XCTAssertEqual(decision(two, passes: false, strong: true), .apply(two))
    }

    // MARK: - A strong correction whose check doesn't pass the strict rule in its time

    func testAStrongCorrectionNobodyDisagreesWithStaysAndTheCheckGoesOnByTheOrdinaryRule() {
        let correction = strongCorrection(alongX: 0.077)
        var attempt = FrameVerificationAttempt(at: 0, stamp: before)
        attempt.correctionWasApplied(correction, estimatedFromViews: [], at: 10, stamp: afterTheCorrection, keptOnItsOwnEvidence: true)
        XCTAssertEqual(attempt.rule(basedOn: rule).toleranceMeters, Double(FrameCorrectionConstants.residualLimitMeters), "strict at first")
        let suspect = ScanAlignmentResult(
            sampleCount: 300, agreeingCount: 100, ignoredSampleCount: 0, medianDistanceMeters: 0.06, verdict: .suspect,
            floorSampleCount: 70, floorOffsetMeters: 0.01, reason: .wallsDoNotMatch, wallDirectionCount: 2
        )
        let unsure = CorrectionVote(forIt: 5, againstIt: 4, onAWall: 200)
        attempt.add(batch([ScanAlignmentSample(position: SIMD3(5, 1, 2), normal: SIMD3(-1, 0, 0), source: .depth)]), at: 12, stamp: afterTheCorrection)
        XCTAssertNil(attempt.outcome(of: suspect, at: 19.9, vote: unsure))
        XCTAssertFalse(attempt.strongCorrectionGoesOnPastItsTime(at: 19.9))
        XCTAssertNil(attempt.outcome(of: suspect, at: 20.1, vote: unsure), "never taken back for its time alone")
        XCTAssertTrue(attempt.strongCorrectionGoesOnPastItsTime(at: 20.1))
        XCTAssertFalse(attempt.strongCorrectionGoesOnPastItsTime(at: 20.6), "once")
        XCTAssertNotNil(attempt.pendingCorrection)
        XCTAssertEqual(attempt.rule(basedOn: rule), rule, "the ordinary rule for the corrected frame")
        let aligned = ScanAlignmentResult(
            sampleCount: 300, agreeingCount: 280, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned,
            floorSampleCount: 70, floorOffsetMeters: 0.01
        )
        XCTAssertNil(attempt.outcome(of: aligned, at: 21, vote: unsure), "its shortest time again")
        XCTAssertEqual(attempt.outcome(of: aligned, at: 21.7, vote: unsure), .passed)
        // Still taken back at once when the samples disagree.
        let against = CorrectionVote(forIt: 3, againstIt: 80, onAWall: 200)
        XCTAssertEqual(attempt.outcome(of: suspect, at: 22, vote: against), .correctionTakenBack)
        // And the ordinary check of the corrected frame ends as any check does.
        XCTAssertEqual(attempt.outcome(of: suspect, at: 20.1 + FrameVerificationRules.timeLimitSeconds, vote: unsure), .failed)
        XCTAssertTrue(attempt.mustUndoCorrection(whenEndingWith: .failed))
    }

    func testTheVoteNeedsEnoughTellingSamplesAndAClearMajority() {
        XCTAssertEqual(CorrectionVote(forIt: 39, againstIt: 0, onAWall: 100).verdict, .cannotTell)
        XCTAssertEqual(CorrectionVote(forIt: 40, againstIt: 0, onAWall: 100).verdict, .forTheCorrection)
        XCTAssertEqual(CorrectionVote(forIt: 30, againstIt: 10, onAWall: 100).verdict, .forTheCorrection)
        XCTAssertEqual(CorrectionVote(forIt: 29, againstIt: 11, onAWall: 100).verdict, .cannotTell)
        XCTAssertEqual(CorrectionVote(forIt: 10, againstIt: 30, onAWall: 100).verdict, .againstTheCorrection)
    }

    func testTheRecorderLinesSayWhy() {
        let correction = strongCorrection(alongX: 0.077)
        let evidence = ComeBackCorrection.Evidence(isStrong: true, text: "evidence=strong (residual 0.008 m)")
        let applied = ComeBackCorrection.recordLine(.apply(correction), settleSamples: 412, evidence: evidence)
        XCTAssertTrue(applied.hasSuffix("settleSamples=412 evidence=strong (residual 0.008 m)"), applied)
        let kept = ComeBackCorrection.keptLine(vote: CorrectionVote(forIt: 48, againstIt: 0, onAWall: 196))
        XCTAssertEqual(kept, "come back correction kept on its own evidence: the samples since it lie closer to the corrected frame (48 of 48 that tell the two apart, 196 on a wall)")
        let weak = ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (residual 0.021 m over 0.015 m)")
        let takenBack = ComeBackCorrection.takenBackLine(secondsSinceTheCorrection: 10.1, givenBack: 0, evidence: weak)
        XCTAssertTrue(takenBack.contains("its evidence was weak (residual 0.021 m over 0.015 m), so it needed a view 30 degrees away"), takenBack)
        for line in [applied, kept, takenBack, ComeBackCorrection.goesOnLine(seconds: 10), ComeBackCorrection.heldBackLine(correction)] {
            XCTAssertFalse(line.contains("\u{2014}"), "no em dash")
        }
    }
}
