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
/// What these replays are, honestly (the review's m1): they are MODELLED ON the two logs, not the logs' own samples,
/// which were never stored. The room is made up (5 by 3.5 m, `MadeUpRooms.rectangle`); the logs' offsets, times, sample
/// counts and the share of each wall direction the logs' checks found (0.98 and 0.99) are used; the sensor noise is
/// chosen to give the logs' residuals (1.2 and 1.9 cm, so the median distances 0.008 and 0.013 m). The loop below is a
/// copy of what the gate does each look (`ScanAlignmentGate.verifyFrame`), calling the same package functions. They show
/// what the rules do with a clean offset in a clean room seen as the logs saw it; they don't show that the logs' own
/// samples were strong. Nothing is tuned to the owner's rooms.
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
    /// The logs' checks: "facing=78 ... share=0.98" and "facing=168 ... share=0.99", here the room's walls facing 180
    /// (x = 5) and 270 (z = 3.5) degrees, as the scan's own result the rules compare with.
    private let scan: ScanAlignmentResult = {
        var result = ScanAlignmentResult(sampleCount: 195, agreeingCount: 192, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned,
                                         floorSampleCount: 87, floorOffsetMeters: 0.006, wallDirectionCount: 2)
        result.depthSampleCount = 282
        result.ruleVersion = ScanAlignmentConstants.ruleVersion
        result.directions = [
            ScanAlignmentDirection(facingDegrees: 180, sampleCount: 89, agreeingCount: 87, inFrontCount: 2, behindCount: 0),
            ScanAlignmentDirection(facingDegrees: 270, sampleCount: 106, agreeingCount: 105, inFrontCount: 1, behindCount: 0),
        ]
        return result
    }()
    private var rule: ScanAlignmentRule { ScanAlignmentRule.forThePositionCheck(after: scan) }
    private let up = SIMD3<Float>(0, 1, 0)
    /// The person stands near the middle of the room and looks at its far corner, as in the logs: two walls (the logs'
    /// "facing=78" and "facing=168") and the floor in front of them.
    private let lookingAtTheCorner = simd_normalize(SIMD3<Float>(2.0, -0.6, 1.6))

    /// One look of the depth sensor at the corner, in the numbers of the scan: about 49 samples on the two walls and 50
    /// on the floor, each off its surface by the sensor's noise.
    private func look(_ noise: inout Noise, sigma: Float, onTheSideWall: Int = 25, onTheEndWall: Int = 24, onTheFloor: Int = 50,
                      sideWallOnly: Bool = false, alsoTheOppositeWall: Bool = false) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        // The corner behind when the person turns round: the wall at x = 0 (facing +x) and the wall at z = 0 (facing +z).
        for _ in 0..<(alsoTheOppositeWall ? 40 : 0) {
            let position = SIMD3<Float>(noise.normal(sigma), noise.uniform(0.4, 2.2), noise.uniform(0.5, 3.0))
            samples.append(ScanAlignmentSample(position: position, normal: SIMD3(1, 0, 0), source: .depth))
        }
        for _ in 0..<(alsoTheOppositeWall ? 40 : 0) {
            let position = SIMD3<Float>(noise.uniform(0.5, 2.0), noise.uniform(0.4, 2.2), noise.normal(sigma))
            samples.append(ScanAlignmentSample(position: position, normal: SIMD3(0, 0, 1), source: .depth))
        }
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
        /// From the numbers of the scan to the numbers the session reports now.
        var sessionFromScan: simd_float4x4
        var attempt: FrameVerificationAttempt
        var correction: FrameCorrection?
        var evidence: ComeBackCorrection.Evidence?
        var lines: [String] = []
        var passedAt: TimeInterval?
        var takenBackAt: TimeInterval?
        var lastVote: CorrectionVote?
        /// The ask to look at the wall on the other side (task 118, the coordinator's follow-up), and when.
        var asked: WorldFrameTexts.Request?
        var askedAt: TimeInterval?
    }

    /// `scanFrameIsKnown`: the room's scan frame was measured at the end of its scan (task 118, review M2); false is a room
    /// scanned before this build, which keeps build 100's behaviour. `looks` replaces what the camera sees (in the
    /// numbers of the scan) on every look.
    private func replay(
        offset: simd_float4x4, sigma: Float, checkBegan: TimeInterval, settled settledAt: TimeInterval, steadySince: TimeInterval,
        until end: TimeInterval, seed: UInt64, scanFrameIsKnown: Bool = true, alsoTheOppositeWall: Bool = false,
        looks: ((inout Noise) -> [ScanAlignmentSample])? = nil, turnsAfterTheAsk: TimeInterval? = nil
    ) -> ComeBackReplay {
        var noise = Noise(state: seed)
        var run = ComeBackReplay(sessionFromScan: offset.inverse, attempt: FrameVerificationAttempt(at: checkBegan, stamp: before))
        var stamp = before
        var steady = steadySince
        var settledAgainAt = settledAt
        // The gate looks every 0.5 s; one of its looks is the moment the pose settled (the log's "pose settled" line).
        let step = FrameVerificationRules.secondsBetweenSamples
        var time = settledAt - ((settledAt - checkBegan) / step).rounded(.down) * step
        while time <= end, run.passedAt == nil {
            let settled = time >= settledAgainAt
            run.attempt.poseSteady(since: steady, at: time)
            // The person turns to the wall on the other side when asked (after `turnsAfterTheAsk`), and looks at the
            // opposite wall as well as the corner from then on.
            let turned = run.askedAt.map { asked in turnsAfterTheAsk.map { time >= asked + $0 } ?? false } ?? false
            let truth = looks?(&noise) ?? look(&noise, sigma: sigma, alsoTheOppositeWall: alsoTheOppositeWall || turned)
            run.attempt.add(batch(moved(truth, by: run.sessionFromScan)), at: time, stamp: stamp)
            var vote = run.attempt.correctionToVoteOn.map {
                ComeBackCorrection.vote(
                    samples: run.attempt.samples, correction: $0.correction, samplesAreInTheCorrectedFrame: $0.samplesAreInTheCorrectedFrame,
                    geometry: room
                )
            }
            if run.attempt.strongCorrectionGoesOnPastItsTime(at: time, vote: vote) {
                run.lines.append("goes on past its time")
            }
            let result = ScanAlignmentCheck.evaluate(samples: run.attempt.samples, geometry: room, rule: run.attempt.rule(basedOn: rule, scan: scan))
            if let proposal = run.attempt.estimateTheOffset(
                geometry: room, scan: scan, isEnabled: true, poseSettled: settled, sampledWhileSettling: true, at: time,
                scanFrameIsKnown: scanFrameIsKnown, isComeBackCheck: true,
                passesWithoutIt: ComeBackCorrection.checkPassesNow(result, secondsOfTheCheck: time - run.attempt.startedAt)
            ) {
                if run.lines.last != proposal.recordLine { run.lines.append(proposal.recordLine) }
                if let facing = run.attempt.considerTheAsk(
                    wallsToSee: ComeBackCorrection.wallsToSee(proposal), asksLeft: run.askedAt == nil ? 2 : 1, at: time
                ) {
                    run.asked = ComeBackCorrection.wayTo(wallFacing: facing, heading: run.attempt.latestHeading)
                    run.askedAt = run.askedAt ?? time
                }
                if let applied = proposal.decision.correction {
                    // The session moves its origin (`WorldOriginChange.applying`): from now on it reports corrected numbers.
                    run.sessionFromScan = applied.transform * run.sessionFromScan
                    run.correction = applied
                    run.evidence = proposal.evidence
                    stamp = afterTheCorrection
                    run.attempt.correctionWasApplied(applied, at: time, stamp: stamp, keptOnItsOwnEvidence: proposal.keptOnItsOwnEvidence)
                    // The app's own move of the origin begins a new steady run of the pose (2 s), and the depth samples
                    // wait 0.2 s after it (`AppOriginMove`); the gate looks again 0.5 s later.
                    steady = time
                    settledAgainAt = time + PoseSettling.settleSeconds
                    time += step
                    continue
                }
            }
            vote = run.attempt.correctionToVoteOn.map {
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

    private var lines: (ComeBackReplay) -> String { { $0.lines.joined(separator: "\n") } }

    // MARK: - The two logs: rooms scanned before this build keep build 100's behaviour (review M2)

    /// Build 100 as it happened: room B was scanned before this build, so its scan frame was never measured. The come
    /// back's correction is applied once at the settle and needs a view 30 degrees away, as in build 100; a person who
    /// stands still sees it taken back after about 10 s (the log: 10.1 s), and the frame as it was passes.
    func testBuild100AsLoggedARoomScannedBeforeThisBuildKeepsBuild100sBehaviour() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100,
                         scanFrameIsKnown: false)
        let correction = try XCTUnwrap(run.correction, lines(run))
        XCTAssertEqual(correction.movedMeters, 0.077, accuracy: 0.008)
        XCTAssertEqual(correction.residualMeters, 0.008, accuracy: 0.003)
        XCTAssertTrue(run.lines.first?.contains("scan frame not measured") == true, lines(run))
        let takenBack = try XCTUnwrap(run.takenBackAt, lines(run))
        XCTAssertEqual(takenBack - 26.578, FrameVerificationRules.timeLimitSeconds, accuracy: 0.6)
        XCTAssertNotNil(run.passedAt)
    }

    func testBuild99AsLoggedARoomScannedBeforeThisBuildKeepsBuild100sBehaviour() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.080, -0.032, 0.071), turnDegrees: -0.94)
        let run = replay(offset: offset, sigma: 0.0193, checkBegan: 41.847, settled: 43.881, steadySince: 41.581, until: 60, seed: 99,
                         scanFrameIsKnown: false)
        let correction = try XCTUnwrap(run.correction, lines(run))
        XCTAssertEqual(correction.movedMeters, 0.111, accuracy: 0.01)
        XCTAssertNotNil(run.takenBackAt, lines(run))
    }

    // MARK: - Modelled on the logs, in a room whose scan frame was measured

    /// The view of both logs: the corner of two walls only, and the walls seen in front of where the scan has them. Along
    /// x the correction rests on one wall, which a bookcase in front of it would fake just as well (review M1): weak, so
    /// not applied, and the check passes at once, with no wait (build 100 opened placing 12.1 s after the settle).
    func testModelledOnBuild100TheCornerViewAloneIsNotEnough() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100)
        XCTAssertNil(run.correction, lines(run))
        XCTAssertTrue(run.lines.first?.contains("none reason=weakEvidence") == true, lines(run))
        XCTAssertTrue(run.lines.first?.contains("held by one wall only") == true, lines(run))
        // The follow-up: the person is asked once to look at the wall behind; without it in 6 s the check carries on.
        let passedAt = try XCTUnwrap(run.passedAt, lines(run))
        XCTAssertLessThanOrEqual(passedAt - 26.578, FrameVerificationRules.askForTheOtherWallSeconds + 0.6, "no wait for a confirmation")
    }

    /// The coordinator's follow-up: the corner view's estimate is weak only because the wall along x rests on one side,
    /// and it says the room is 7.6 cm off along x, so the person is asked once, calmly, to look at the wall behind them
    /// (the wall at x = 0, behind someone facing the far corner). They turn 2 s later; the estimate becomes strong and is
    /// applied and kept as usual.
    func testTheCornerViewAsksForTheWallBehindAndKeepsTheCorrectionWhenItIsSeen() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100,
                         turnsAfterTheAsk: 2)
        XCTAssertEqual(run.asked, .toSeeTheWallBehind, lines(run))
        let askedAt = try XCTUnwrap(run.askedAt)
        XCTAssertEqual(askedAt, 26.578, accuracy: 0.01, "asked at the settle")
        let correction = try XCTUnwrap(run.correction, lines(run))
        XCTAssertEqual(correction.movedMeters, 0.077, accuracy: 0.01)
        XCTAssertEqual(run.evidence?.isStrong, true, lines(run))
        XCTAssertNil(run.takenBackAt)
        let passedAt = try XCTUnwrap(run.passedAt, lines(run))
        XCTAssertLessThan(passedAt - askedAt, FrameVerificationRules.askForTheOtherWallSeconds + PoseSettling.settleSeconds + 0.6)
        XCTAssertLessThan(offMeters(run), 0.015)
    }

    /// The person doesn't turn: after the ask's 6 s the check carries on as before (placing opens on the frame as it is,
    /// nothing blocks), and the ask isn't repeated.
    func testWhenTheWallBehindIsNotSeenInTimeTheCheckCarriesOn() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100)
        XCTAssertEqual(run.asked, .toSeeTheWallBehind)
        XCTAssertNil(run.correction, lines(run))
        let passedAt = try XCTUnwrap(run.passedAt, lines(run))
        let askedAt = try XCTUnwrap(run.askedAt)
        XCTAssertGreaterThanOrEqual(passedAt - askedAt, FrameVerificationRules.askForTheOtherWallSeconds)
        XCTAssertLessThan(passedAt - askedAt, FrameVerificationRules.askForTheOtherWallSeconds + 0.6)
    }

    /// Which way to look, from the way the camera looks: the wall to see lies the way the one wall that held the axis
    /// faces (its face points across the room to the other one).
    func testTheAskNamesTheWayToLook() {
        let weakOneSided = ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (...)", wallsToSee: [180])
        let proposal = ComeBackCorrection.Proposal(
            estimate: .correction(strongCorrection(alongX: 0.076)), evidence: weakOneSided,
            decision: .none(.weakEvidence, detail: ""), keptOnItsOwnEvidence: false, recordLine: ""
        )
        func heading(_ degrees: Float) -> SIMD3<Float> { SIMD3(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180)) }
        XCTAssertEqual(ComeBackCorrection.askForTheOtherWall(proposal, heading: heading(0)), .toSeeTheWallBehind)
        XCTAssertEqual(ComeBackCorrection.askForTheOtherWall(proposal, heading: heading(180)), .toHoldOnThatWall, "already facing it")
        XCTAssertEqual(ComeBackCorrection.askForTheOtherWall(proposal, heading: heading(90)), .toSeeTheWallOnTheRight)
        XCTAssertEqual(ComeBackCorrection.askForTheOtherWall(proposal, heading: heading(270)), .toSeeTheWallOnTheLeft)
        XCTAssertEqual(ComeBackCorrection.askForTheOtherWall(proposal, heading: nil), .toSeeTheWallAcross)
        // Weak for anything else (the residual, too few samples): no ask, as before.
        var otherwiseWeak = proposal
        otherwiseWeak.evidence = ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (residual 0.021 m over 0.015 m)")
        XCTAssertNil(ComeBackCorrection.askForTheOtherWall(otherwiseWeak, heading: heading(0)))
        var applied = proposal
        applied.decision = .apply(strongCorrection(alongX: 0.076))
        XCTAssertNil(ComeBackCorrection.askForTheOtherWall(applied, heading: heading(0)))
    }

    func testTheAskIsOneCalmLineOfInformation() {
        XCTAssertEqual(AppMessage.annotateLookAtTheOtherWall.kind, .information)
        let lines = AppMessage.annotateLookAtTheOtherWall.texts
        XCTAssertTrue(lines.contains("Look at the wall behind you for a moment so the iPad can line the room up"), "\(lines)")
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines.contains("Hold the iPad on this wall for a moment"), "\(lines)")
        for request in [WorldFrameTexts.Request.toSeeTheWallBehind, .toSeeTheWallOnTheLeft, .toSeeTheWallOnTheRight, .toSeeTheWallAcross, .toHoldOnThatWall] {
            XCTAssertTrue(lines.contains(WorldFrameTexts.verifyingMessage(asking: request)), request.rawValue)
        }
        for line in lines {
            XCTAssertFalse(line.contains("\u{2014}"))
            for word in ["tracking", "frame", "coordinate", "relocalize", "features"] {
                XCTAssertFalse(line.lowercased().contains(word), line)
            }
        }
        XCTAssertEqual(FrameVerificationRules.askForTheOtherWallSeconds, 6)
    }

    /// Third review: the same offset the other way (the walls seen behind where the scan has them) is no proof on its
    /// own any more (a recess, a bay or a glass wall the model flattened looks the same): weak, the ask for the wall on
    /// the other side, and without it nothing is applied.
    func testModelledOnBuild100WallsSeenBehindTheirPlaceAreNotEnoughAlone() throws {
        let offset = offsetOfTheLog(shift: SIMD3(-0.076, -0.005, 0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100)
        XCTAssertNil(run.correction, lines(run))
        XCTAssertEqual(run.asked, .toSeeTheWallBehind, lines(run))
    }

    /// The log's own offset, with the opposite wall in view too: both walls of the axis hold it. Strong and kept.
    func testModelledOnBuild100WithTheOppositeWallInViewTooItIsKept() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.012, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 45, seed: 100,
                         alsoTheOppositeWall: true)
        XCTAssertNotNil(run.correction, lines(run))
        XCTAssertEqual(run.evidence?.isStrong, true, lines(run))
        let passedAt = try XCTUnwrap(run.passedAt, lines(run))
        XCTAssertLessThanOrEqual(passedAt - 26.578, 2.6)
        XCTAssertLessThan(offMeters(run), 0.015)
    }

    /// Build 99's offset (11.1 cm and -0.94 degrees, residual about 0.013 m), modelled in a measured room: the corner
    /// view asks for the wall behind; once it is seen, both walls of each axis agree on the shift, and it is kept.
    func testModelledOnBuild99TheAskThenBothWallsKeepIt() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.080, -0.032, 0.071), turnDegrees: -0.94)
        let run = replay(offset: offset, sigma: 0.0193, checkBegan: 41.847, settled: 43.881, steadySince: 41.581, until: 70, seed: 99,
                         turnsAfterTheAsk: 1.5)
        XCTAssertNotNil(run.asked, lines(run))
        let correction = try XCTUnwrap(run.correction, lines(run))
        XCTAssertEqual(correction.movedMeters, 0.111, accuracy: 0.015)
        XCTAssertEqual(run.evidence?.isStrong, true, lines(run))
        XCTAssertNil(run.takenBackAt)
        XCTAssertNotNil(run.passedAt, lines(run))
        XCTAssertLessThan(offMeters(run), 0.025)
    }

    /// Noisier walls (residual about 2 cm) seen from both sides: weak, so not applied, and nothing waits.
    func testWeakEvidenceIsNotAppliedAndPlacingDoesNotWait() throws {
        let offset = offsetOfTheLog(shift: SIMD3(0.076, -0.005, -0.014), turnDegrees: -0.07)
        let run = replay(offset: offset, sigma: 0.03, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 40, seed: 7,
                         alsoTheOppositeWall: true)
        XCTAssertNil(run.correction, lines(run))
        XCTAssertTrue(run.lines.first?.contains("none reason=weakEvidence") == true, lines(run))
        XCTAssertTrue(run.lines.first?.contains("evidence=weak (residual") == true, lines(run))
        let passedAt = try XCTUnwrap(run.passedAt)
        XCTAssertLessThanOrEqual(passedAt - 26.578, 0.6, "no wait for a confirmation")
    }

    // MARK: - Flat things the room model doesn't have, in front of one wall (review M1)

    /// A bookcase, a wardrobe, a whiteboard on a stand, a drawn curtain: 15 to 30 cm in front of the wall at x = 5, which
    /// the model doesn't have there. The frame is right. Seen with only that wall and its neighbour, as in the logs, the
    /// fit could slide the room by the thing's depth; it must not be applied.
    func testAFlatThingInFrontOfOneWallNeverMovesTheRoom() {
        let things: [(name: String, depth: Float, sigma: Float)] = [
            ("bookcase", 0.25, 0.012), ("wardrobe", 0.30, 0.010), ("whiteboard", 0.15, 0.008), ("curtain", 0.20, 0.02),
        ]
        for thing in things {
            let run = replay(
                offset: matrix_identity_float4x4, sigma: thing.sigma, checkBegan: 25.057, settled: 26.578, steadySince: 24.578, until: 40,
                seed: 31, looks: { noise in
                    var seen = self.look(&noise, sigma: thing.sigma, sideWallOnly: true)
                    // Its face, where the wall is in the model.
                    seen = seen.map { sample in
                        guard sample.normal == SIMD3(-1, 0, 0) else { return sample }
                        var front = sample
                        front.position.x -= thing.depth
                        return front
                    }
                    for _ in 0..<24 {
                        let position = SIMD3<Float>(noise.uniform(3.0, 4.6), noise.uniform(0.4, 2.2), 3.5 + noise.normal(thing.sigma))
                        seen.append(ScanAlignmentSample(position: position, normal: SIMD3(0, 0, -1), source: .depth))
                    }
                    return seen
                }
            )
            XCTAssertNil(run.correction, "\(thing.name): \(lines(run))")
            XCTAssertLessThan(offMeters(run), 0.0001, thing.name)
        }
    }

    /// The vote, per facing: a wrong correction fitted to a bookcase 25 cm in front of the wall at x = 5, then a view
    /// with the bookcase's face and the real wall above it. The real wall now lies behind its place in the corrected
    /// frame, which nothing in a room can do (second review S1), so that facing alone takes it back.
    func testOneFacingClearlyAgainstTakesTheCorrectionBack() throws {
        let correction = strongCorrection(alongX: 0.25)
        var noise = Noise(state: 8)
        var samples: [ScanAlignmentSample] = []
        // In the corrected numbers: the face of the bookcase, moved by the wrong correction onto x = 5 (most of the view;
        // the fourth review: the real wall's samples well behind it still vote against).
        for _ in 0..<60 {
            samples.append(ScanAlignmentSample(position: SIMD3(5 + noise.normal(0.01), noise.uniform(0.4, 1.8), noise.uniform(0.5, 3)), normal: SIMD3(-1, 0, 0), source: .depth))
        }
        // The real wall above the bookcase, which the wrong correction moved 25 cm behind its place.
        for _ in 0..<45 {
            samples.append(ScanAlignmentSample(position: SIMD3(5.25 + noise.normal(0.01), noise.uniform(1.9, 2.4), noise.uniform(0.5, 3)), normal: SIMD3(-1, 0, 0), source: .depth))
        }
        let vote = ComeBackCorrection.vote(samples: samples, correction: correction, samplesAreInTheCorrectedFrame: true, geometry: room)
        XCTAssertEqual(vote.verdict, .againstTheCorrection, vote.text)
        XCTAssertEqual(vote.facingsAgainst, [180])
        XCTAssertTrue(vote.text.contains("facing 180"), vote.text)
    }

    // MARK: - The checks after a correction (review S1, S2, S3)

    private func strongCorrection(alongX meters: Float) -> FrameCorrection {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(meters, 0, 0, 1)
        var correction = FrameCorrection(
            transform: transform, yawDegrees: 0, shift: SIMD3(meters, 0, 0), matchedWallSamples: 200, residualMeters: 0.008,
            shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100]
        )
        correction.facingSupport = [0, 90, 180, 270].map { FacingSupport(degrees: $0, samples: 50, medianAfter: 0) }
        return correction
    }

    private let aligned = ScanAlignmentResult(sampleCount: 300, agreeingCount: 280, ignoredSampleCount: 0, medianDistanceMeters: 0.02,
                                              verdict: .aligned, floorSampleCount: 70, floorOffsetMeters: 0.01, wallDirectionCount: 2)
    private let suspect = ScanAlignmentResult(sampleCount: 300, agreeingCount: 100, ignoredSampleCount: 0, medianDistanceMeters: 0.06,
                                              verdict: .suspect, floorSampleCount: 70, floorOffsetMeters: 0.01, reason: .wallsDoNotMatch,
                                              wallDirectionCount: 2)
    private let unsure = CorrectionVote(forIt: 5, againstIt: 4, onAWall: 200)
    private let forIt = CorrectionVote(forIt: 80, againstIt: 3, onAWall: 200)
    private let against = CorrectionVote(forIt: 3, againstIt: 80, onAWall: 200)

    private func strongPending() -> FrameVerificationAttempt {
        var attempt = FrameVerificationAttempt(at: 0, stamp: before)
        attempt.correctionWasApplied(strongCorrection(alongX: 0.077), estimatedFromViews: [], at: 10, stamp: afterTheCorrection, keptOnItsOwnEvidence: true)
        attempt.add(batch([ScanAlignmentSample(position: SIMD3(5, 1, 2), normal: SIMD3(-1, 0, 0), source: .depth)]), at: 12, stamp: afterTheCorrection)
        return attempt
    }

    /// S1: a strong correction the strict rule never confirmed in its time is kept only when the samples vote for it.
    func testPastItsTimeAStrongCorrectionStaysOnlyWhenTheVoteIsForIt() {
        var split = strongPending()
        XCTAssertEqual(split.rule(basedOn: rule).toleranceMeters, Double(FrameCorrectionConstants.residualLimitMeters), "strict at first")
        XCTAssertNil(split.outcome(of: suspect, at: 19.9, vote: unsure))
        XCTAssertFalse(split.strongCorrectionGoesOnPastItsTime(at: 20.1, vote: unsure))
        XCTAssertEqual(split.outcome(of: suspect, at: 20.1, vote: unsure), .correctionTakenBack, "not confirmed, and no vote for it")

        var voted = strongPending()
        XCTAssertTrue(voted.strongCorrectionGoesOnPastItsTime(at: 20.1, vote: forIt))
        XCTAssertFalse(voted.strongCorrectionGoesOnPastItsTime(at: 20.6, vote: forIt), "once")
        XCTAssertEqual(voted.rule(basedOn: rule), rule, "the ordinary rule for the corrected frame")
        XCTAssertNil(voted.outcome(of: aligned, at: 21, vote: forIt), "its shortest time again")
        XCTAssertEqual(voted.outcome(of: aligned, at: 21.7, vote: forIt), .passed)
        XCTAssertEqual(voted.outcome(of: suspect, at: 22, vote: against), .correctionTakenBack, "still taken back when the samples disagree")
        XCTAssertEqual(voted.outcome(of: suspect, at: 20.1 + FrameVerificationRules.timeLimitSeconds, vote: forIt), .failed)
        XCTAssertTrue(voted.mustUndoCorrection(whenEndingWith: .failed))
    }

    /// S2: after a strong correction was taken back, a check that can't tell the two frames apart passes as build 100's
    /// did; only samples that clearly say the correction was right hold the frame as it was back.
    func testAfterATakeBackOnlyAClearVoteForTheCorrectionHoldsBackAPass() {
        var attempt = strongPending()
        attempt.correctionWasTakenBack(at: 13)
        XCTAssertNotNil(attempt.heldBackBy)
        attempt.add(batch([ScanAlignmentSample(position: SIMD3(5, 1, 2), normal: SIMD3(-1, 0, 0), source: .depth)]), at: 13.5, stamp: afterTheTakeBack)
        XCTAssertFalse(attempt.holdsBackAPass(vote: unsure))
        XCTAssertEqual(attempt.outcome(of: aligned, at: 15.1, vote: unsure), .passed)
        XCTAssertFalse(attempt.holdsBackAPass(vote: against))
        XCTAssertTrue(attempt.holdsBackAPass(vote: forIt))
        XCTAssertNil(attempt.outcome(of: aligned, at: 15.1, vote: forIt))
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

    /// Third review: along each axis the correction moves by more than 3 cm, both opposite walls are seen (40 samples
    /// each) and each wall's median lies on it after the fit, within the strong residual. Nothing else holds an axis.
    func testEveryAxisTheCorrectionMovesAlongIsHeldByBothWallsWhoseMediansAgree() {
        let good = strongCorrection(alongX: 0.077)
        XCTAssertTrue(ComeBackCorrection.evidence(of: good, settleSamples: settleSamples(of: good), geometry: room, scan: nil).isStrong)

        var oneSide = good
        oneSide.facingSupport = [FacingSupport(degrees: 180, samples: 100, medianAfter: 0), FacingSupport(degrees: 270, samples: 100, medianAfter: 0)]
        let weak = ComeBackCorrection.evidence(of: oneSide, settleSamples: settleSamples(of: good), geometry: room, scan: nil)
        XCTAssertFalse(weak.isStrong)
        XCTAssertTrue(weak.text.contains("held by one wall only"), weak.text)
        XCTAssertEqual(weak.wallsToSee, [180])

        var few = good
        few.facingSupport[0].samples = 39
        XCTAssertFalse(ComeBackCorrection.evidence(of: few, settleSamples: settleSamples(of: good), geometry: room, scan: nil).isStrong)

        var apart = good
        apart.facingSupport[0].medianAfter = 0.03
        let disagree = ComeBackCorrection.evidence(of: apart, settleSamples: settleSamples(of: good), geometry: room, scan: nil)
        XCTAssertFalse(disagree.isStrong)
        XCTAssertTrue(disagree.text.contains("don't agree on the shift"), disagree.text)
        XCTAssertEqual(disagree.wallsToSee, [], "both walls are in view: nothing to ask for")

        // Along z it moves 1 cm only, so one wall is enough there.
        var smallAcross = good
        smallAcross.facingSupport = [FacingSupport(degrees: 0, samples: 50, medianAfter: 0), FacingSupport(degrees: 180, samples: 50, medianAfter: 0.005),
                                     FacingSupport(degrees: 270, samples: 100, medianAfter: 0)]
        XCTAssertTrue(ComeBackCorrection.evidence(of: smallAcross, settleSamples: settleSamples(of: good), geometry: room, scan: nil).isStrong)
    }

    func testTheLimitsOfStrongEvidence() {
        XCTAssertEqual(ComeBackCorrection.strongResidualMeters, 0.015)
        XCTAssertEqual(ComeBackCorrection.strongWallSamples, 150)
        XCTAssertEqual(ComeBackCorrection.strongSamplesPerDirection, 40)
        XCTAssertEqual(ComeBackCorrection.strongOffsetMeters, 0.03)
    }

    func testTheEstimateNamesItsWallSamplesPerDirectionAndEachWallsMedian() throws {
        let offset = offsetOfTheLog(shift: SIMD3(-0.076, -0.005, 0.014), turnDegrees: -0.07)
        var noise = Noise(state: 1)
        var samples: [ScanAlignmentSample] = []
        for _ in 0..<4 { samples += look(&noise, sigma: 0.012) }
        let estimate = FrameCorrectionEstimator.estimate(samples: moved(samples, by: offset.inverse), geometry: room)
        let correction = try XCTUnwrap(estimate.proposedCorrection)
        XCTAssertEqual(correction.wallSamplesPerDirection.count, 2)
        XCTAssertEqual(correction.wallSamplesPerDirection.reduce(0, +), correction.matchedWallSamples)
        XCTAssertGreaterThanOrEqual(correction.wallSamplesPerDirection.min() ?? 0, 90)
        let east = try XCTUnwrap(correction.facingSupport.first { Int($0.degrees.rounded()) == 180 })
        XCTAssertEqual(east.medianAfter, 0, accuracy: 0.005, "on its wall after the fit")
        XCTAssertGreaterThan(east.samples, 80)
    }

    // MARK: - The decision

    private func decision(_ correction: FrameCorrection, strong: Bool) -> ComeBackCorrection.Decision {
        let evidence = ComeBackCorrection.Evidence(isStrong: strong, text: strong ? "evidence=strong" : "evidence=weak")
        return ComeBackCorrection.decision(
            estimate: .correction(correction), isComeBack: true, isEnabled: true, correctionsSoFar: 0, evidence: evidence
        )
    }

    /// The alignment audit's M2, in a measured room: a strong correction of any size above the estimate's own floor is
    /// applied (it costs no wait); a weak one never is.
    func testEveryStrongCorrectionIsAppliedAndNoWeakOne() {
        let four = strongCorrection(alongX: 0.04)
        XCTAssertEqual(decision(four, strong: true), .apply(four))
        XCTAssertEqual(decision(four, strong: false), .none(.weakEvidence, detail: ComeBackCorrection.sizeText(four) + " evidence=weak"))
        let two = strongCorrection(alongX: 0.025)
        XCTAssertEqual(decision(two, strong: true), .apply(two))
    }

    func testTheVoteNeedsEnoughTellingSamplesAndAClearMajority() {
        XCTAssertEqual(CorrectionVote(forIt: 39, againstIt: 0, onAWall: 100).verdict, .cannotTell)
        XCTAssertEqual(CorrectionVote(forIt: 40, againstIt: 0, onAWall: 100).verdict, .forTheCorrection)
        XCTAssertEqual(CorrectionVote(forIt: 30, againstIt: 10, onAWall: 100).verdict, .forTheCorrection)
        XCTAssertEqual(CorrectionVote(forIt: 29, againstIt: 11, onAWall: 100).verdict, .cannotTell)
        XCTAssertEqual(CorrectionVote(forIt: 10, againstIt: 30, onAWall: 100).verdict, .againstTheCorrection)
        XCTAssertEqual(CorrectionVote(forIt: 60, againstIt: 45, onAWall: 120, facingsAgainst: [0]).verdict, .againstTheCorrection,
                       "one facing clearly against is enough")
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
        let notVoted = ComeBackCorrection.takenBackLine(notConfirmedIn: 10, vote: unsure)
        XCTAssertTrue(notVoted.hasPrefix("come back correction taken back: not confirmed by the strict rule in 10.0 s and the samples since"), notVoted)
        for line in [applied, kept, takenBack, notVoted, ComeBackCorrection.goesOnLine(seconds: 10), ComeBackCorrection.heldBackLine(correction)] {
            XCTAssertFalse(line.contains("\u{2014}"), "no em dash")
        }
    }
}
