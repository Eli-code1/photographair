import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 118, the second review (task-118-review2.md) with the coordinator's decisions: the building can fake "held from
/// behind" (M1), a pass must carry the stamp of its samples (M2), only a sample behind its wall votes against (S1), the
/// ask's direction follows the person (S2), and the minors. Made-up rooms and noise; nothing tuned to the owner's rooms.
final class StrongCorrectionSecondReviewTests: XCTestCase {
    private typealias Noise = PlacementAlignmentTests.SeededNoise

    private let up = SIMD3<Float>(0, 1, 0)

    /// The 5 by 3.5 m room, with `openings` (a window or a door) in the wall at x = 5.
    private func room(openings: [RoomSurface] = []) -> RoomGeometry {
        var geometry = MadeUpRooms.rectangle()
        geometry.surfaces += openings
        return geometry
    }

    /// A window or door in the wall at x = 5 (facing -x), from `z` to `z + width`, from `bottom` to `top`.
    private func opening(_ kind: SurfaceKind, z: Float, width: Float, bottom: Float, top: Float) -> RoomSurface {
        let x = SIMD3<Float>(0, 0, 1), y = up, normal = SIMD3<Float>(-1, 0, 0)
        let matrix = simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(normal, 0), SIMD4(5, (bottom + top) / 2, z + width / 2, 1)))
        return RoomSurface(kind: kind, transform: try! SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: top - bottom, z: 0))
    }

    private func east(_ count: Int, x: Float, z: ClosedRange<Float>, y: ClosedRange<Float>, noise: inout Noise) -> [ScanAlignmentSample] {
        (0..<count).map { _ in
            ScanAlignmentSample(position: SIMD3(x + noise.normal(0.008), noise.uniform(y.lowerBound, y.upperBound), noise.uniform(z.lowerBound, z.upperBound)),
                                normal: SIMD3(-1, 0, 0), source: .depth)
        }
    }

    private func north(_ count: Int, noise: inout Noise) -> [ScanAlignmentSample] {
        (0..<count).map { _ in
            ScanAlignmentSample(position: SIMD3(noise.uniform(3.0, 4.7), noise.uniform(0.4, 2.2), 3.5 + noise.normal(0.008)), normal: SIMD3(0, 0, -1), source: .depth)
        }
    }

    private func floor(_ count: Int, noise: inout Noise) -> [ScanAlignmentSample] {
        (0..<count).map { _ in
            ScanAlignmentSample(position: SIMD3(noise.uniform(2.6, 4.6), noise.normal(0.008), noise.uniform(1.4, 3.1)), normal: up, source: .depth)
        }
    }

    private func proposal(_ samples: [ScanAlignmentSample], in geometry: RoomGeometry) -> ComeBackCorrection.Proposal {
        ComeBackCorrection.propose(samples: samples, geometry: geometry, scan: nil, isEnabled: true, correctionsSoFar: 0, scanFrameIsKnown: true)
    }

    // MARK: - M1: the building can't fake "held from behind"

    /// The frame is right. The corner view of a window wall whose closed blinds hang 12 cm back in the window and fill
    /// 70 percent of what the iPad sees of that wall, and the clean wall beside it. Nothing may be applied.
    func testBlindsBackInAWindowNeverMoveTheRoom() {
        var noise = Noise(state: 51)
        let window = opening(.window, z: 1.8, width: 1.2, bottom: 0.9, top: 2.1)
        let samples = east(105, x: 5.12, z: 1.85...2.95, y: 0.95...2.05, noise: &noise)
            + east(45, x: 5, z: 1.6...3.3, y: 0.3...0.7, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let found = proposal(samples, in: room(openings: [window]))
        XCTAssertNil(found.decision.correction, found.recordLine)
    }

    /// A door that sits 10 cm back in its frame, filling most of the view of its wall.
    func testARecessedDoorNeverMovesTheRoom() {
        var noise = Noise(state: 52)
        let door = opening(.door, z: 2.0, width: 0.9, bottom: 0, top: 2.05)
        let samples = east(105, x: 5.10, z: 2.05...2.85, y: 0.3...2.0, noise: &noise)
            + east(45, x: 5, z: 1.6...1.85, y: 0.3...2.2, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let found = proposal(samples, in: room(openings: [door]))
        XCTAssertNil(found.decision.correction, found.recordLine)
    }

    /// An alcove 15 cm deep that the model flattened (no opening in the model), 70 percent of the view of that wall: the
    /// wall face around it stays on its plane, so the wall did not move as a whole.
    func testAnAlcoveTheModelFlattenedNeverMovesTheRoom() {
        var noise = Noise(state: 53)
        let samples = east(105, x: 5.15, z: 2.0...3.0, y: 0.4...2.2, noise: &noise)
            + east(45, x: 5, z: 1.5...1.85, y: 0.4...2.2, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let found = proposal(samples, in: room())
        XCTAssertNil(found.decision.correction, found.recordLine)
    }

    /// The room really is 20 cm off (its walls seen behind their place), with a bookcase 10 cm deep covering most of the
    /// wall in view. The fit lands on the bookcase and would undershoot by 10 cm; the wall's own samples, left 10 cm
    /// behind the fitted wall, say the fit sits on something in front of it. Not strong, not applied.
    func testAnOffsetDeeperThanABookcaseIsNotUndershot() {
        var noise = Noise(state: 54)
        let samples = east(100, x: 5.10, z: 1.6...3.0, y: 0.3...1.8, noise: &noise)
            + east(45, x: 5.20, z: 1.6...3.0, y: 1.9...2.4, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let found = proposal(samples, in: room())
        XCTAssertNil(found.decision.correction, found.recordLine)
        // Refused either way: the wall's samples behind the fitted wall make that facing disagree (cannot tell), or, with
        // fewer of them, the axis is not held ("... behind the wall facing 180 after the fit").
        XCTAssertTrue(found.recordLine.contains("reason=cannotTell") || found.recordLine.contains("behind the wall facing 180 after the fit"),
                      found.recordLine)
    }

    /// The rule itself: 40 or more samples well behind a fitted wall leave its axis unheld, whatever lay behind before.
    func testSamplesBehindTheFittedWallLeaveItsAxisUnheld() {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(-0.10, 0, 0, 1)
        var correction = FrameCorrection(transform: transform, yawDegrees: 0, shift: SIMD3(-0.10, 0, 0), matchedWallSamples: 245,
                                         residualMeters: 0.008, shareWithinResidualLimit: 0.9, wallSamplesPerDirection: [145, 100])
        correction.facingSupport = [FacingSupport(degrees: 180, samples: 145, behindBefore: 145, behindAfter: 45),
                                    FacingSupport(degrees: 270, samples: 100, behindBefore: 0, behindAfter: 0)]
        let lacks = ComeBackCorrection.oneSidedAxes(of: correction).map(\.line)
        XCTAssertTrue(lacks.contains { $0.contains("45 samples lie more than 5 cm behind the wall facing 180 after the fit") }, "\(lacks)")
    }

    /// A real offset moves a wall as a whole: every sample of it behind its place. That still holds the axis.
    func testAWallSeenWhollyBehindItsPlaceStillHoldsTheAxis() throws {
        var noise = Noise(state: 55)
        let samples = east(150, x: 5.08, z: 1.6...3.2, y: 0.4...2.2, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let found = proposal(samples, in: room())
        let correction = try XCTUnwrap(found.decision.correction, found.recordLine)
        XCTAssertEqual(correction.shift.x, -0.08, accuracy: 0.01)
    }

    // MARK: - M2: a pass carries the stamp of its samples

    /// The gate keeps the stamp its samples were taken in and checks it after every wait (the vote, the estimate); a
    /// pass sent with that stamp after the frame changed doesn't count.
    func testAPassFromBeforeAFrameChangeDoesNotCount() {
        let first = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 0)
        var attempt = FrameVerificationAttempt(at: 0, stamp: first)
        attempt.add(DepthSampleBatch(status: .sampled, samples: [ScanAlignmentSample(position: SIMD3(5, 1, 2), normal: SIMD3(-1, 0, 0), source: .depth)],
                                     cameraForward: SIMD3(1, 0, 0)), at: 0.5, stamp: first)
        XCTAssertTrue(attempt.samplesStillStand(stampNow: first))
        let changed = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 1)
        XCTAssertFalse(attempt.samplesStillStand(stampNow: changed), "the frame changed during a wait: look again")

        var machine = WorldFrameStateMachine()
        machine.handle(.cameBackFromTheSavedMap, at: 1)
        var time = 1.01
        for _ in 0..<WorldFrameConstants.requiredStableReadings {
            machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: time)
            time += 0.015
        }
        XCTAssertEqual(machine.state, .unverified)
        let ofTheSamples = machine.disturbances
        machine.handle(.framePutBack, at: 2)
        machine.handle(.physicalVerification(passed: true, disturbance: ofTheSamples), at: 2.1)
        XCTAssertEqual(machine.state, .unverified, "the samples' stamp: the pass doesn't count")
    }

    // MARK: - S1: only a sample behind its wall votes against

    /// A right 8 cm correction, then a view of one wall 80 percent covered by a radiator 9 cm deep. In the frame before,
    /// the radiator's face lies on the wall; in the corrected frame, 9 cm in front of it. Furniture in front of a wall is
    /// no vote: kept.
    func testARadiatorOnOneWallDoesNotTakeARightCorrectionBack() {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(-0.08, 0, 0, 1)
        let correction = FrameCorrection(transform: transform, yawDegrees: 0, shift: SIMD3(-0.08, 0, 0), matchedWallSamples: 200,
                                         residualMeters: 0.008, shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100])
        var noise = Noise(state: 56)
        let samples = east(80, x: 4.91, z: 1.6...3.2, y: 0.3...0.9, noise: &noise) + east(20, x: 5, z: 1.6...3.2, y: 1.0...2.2, noise: &noise)
        let vote = ComeBackCorrection.vote(samples: samples, correction: correction, samplesAreInTheCorrectedFrame: true, geometry: room())
        XCTAssertNotEqual(vote.verdict, .againstTheCorrection, vote.text)
        XCTAssertEqual(vote.facingsAgainst, [])
    }

    /// m4: two walls facing nearly the same way (RoomPlan's are seldom exactly parallel) are one facing in the vote.
    func testTheVoteGroupsNearlyParallelWallsAsOneFacing() {
        var geometry = room()
        // A second wall facing -x, 3 degrees off, in the far corner.
        let turned = simd_quatf(angle: 3 * .pi / 180, axis: up)
        let normal = turned.act(SIMD3<Float>(-1, 0, 0)), along = turned.act(SIMD3<Float>(0, 0, 1))
        let matrix = simd_float4x4(columns: (SIMD4(along, 0), SIMD4(up, 0), SIMD4(normal, 0), SIMD4(4.0, 1.5, 0.6, 1)))
        geometry.surfaces.append(RoomSurface(kind: .wall, transform: try! SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 1, y: 3, z: 0)))
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(0.1, 0, 0, 1)
        let wrong = FrameCorrection(transform: transform, yawDegrees: 0, shift: SIMD3(0.1, 0, 0), matchedWallSamples: 200,
                                    residualMeters: 0.008, shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100])
        var noise = Noise(state: 57)
        // In the corrected numbers, both walls seen 10 cm behind their place: 25 samples each, 50 together.
        var samples = east(25, x: 5.10, z: 1.6...3.2, y: 0.4...2.2, noise: &noise)
        for _ in 0..<25 {
            let onTheWall = SIMD3<Float>(4.0, noise.uniform(0.4, 2.2), 0.6) + along * noise.uniform(-0.4, 0.4)
            samples.append(ScanAlignmentSample(position: onTheWall - normal * 0.10, normal: normal, source: .depth))
        }
        let vote = ComeBackCorrection.vote(samples: samples, correction: wrong, samplesAreInTheCorrectedFrame: true, geometry: geometry)
        XCTAssertEqual(vote.facingsAgainst.count, 1, vote.text)
    }

    // MARK: - S2, m2, m3: the ask

    private func heading(_ degrees: Float) -> SIMD3<Float> { SIMD3(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180)) }

    private func batch(heading degrees: Float) -> DepthSampleBatch {
        DepthSampleBatch(status: .sampled, samples: [ScanAlignmentSample(position: SIMD3(5, 1, 2), normal: SIMD3(-1, 0, 0), source: .depth)],
                         cameraForward: heading(degrees))
    }

    private let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 0)
    private let suspect = ScanAlignmentResult(sampleCount: 300, agreeingCount: 100, ignoredSampleCount: 0, medianDistanceMeters: 0.06,
                                              verdict: .suspect, floorSampleCount: 70, floorOffsetMeters: 0.01, reason: .wallsDoNotMatch,
                                              wallDirectionCount: 2)

    /// S2: the direction follows the person on every look, and once they face the wall the line says to hold it there.
    func testTheAskFollowsThePersonAndThenSaysToHoldTheWall() throws {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 0), at: 0.5, stamp: stamp)
        XCTAssertEqual(try XCTUnwrap(attempt.considerTheAsk(wallsToSee: [180], mayStartAnAsk: true, at: 1)), 180)
        XCTAssertEqual(attempt.request(for: suspect, at: 1), .toSeeTheWallBehind)
        attempt.add(batch(heading: 90), at: 1.5, stamp: stamp)
        XCTAssertEqual(attempt.request(for: suspect, at: 1.5), .toSeeTheWallOnTheRight)
        attempt.add(batch(heading: 175), at: 2, stamp: stamp)
        XCTAssertEqual(attempt.request(for: suspect, at: 2), .toHoldOnThatWall)
        XCTAssertNotEqual(attempt.request(for: suspect, at: 7.1), .toHoldOnThatWall, "after its 6 s the ordinary line")
    }

    /// m2: both axes rest on one wall each: after the first wall (seen, or its 6 s over), the second, with 6 s of its own.
    func testTwoOneSidedAxesAskForOneWallAfterTheOther() throws {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 45), at: 0.5, stamp: stamp)
        XCTAssertEqual(attempt.considerTheAsk(wallsToSee: [180, 270], mayStartAnAsk: true, at: 1), 180)
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [180, 270], mayStartAnAsk: true, at: 2), "the first ask goes on")
        // The wall at x = 0 seen: only the other axis rests on one wall now.
        XCTAssertEqual(attempt.considerTheAsk(wallsToSee: [270], mayStartAnAsk: true, at: 3), 270)
        XCTAssertTrue(attempt.waitsForTheOtherWall(at: 8.9))
        XCTAssertFalse(attempt.waitsForTheOtherWall(at: 9.1))
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [270], mayStartAnAsk: true, at: 9.1), "each wall is asked for once")

        var timedOut = FrameVerificationAttempt(at: 0, stamp: stamp)
        timedOut.add(batch(heading: 45), at: 0.5, stamp: stamp)
        XCTAssertEqual(timedOut.considerTheAsk(wallsToSee: [180, 270], mayStartAnAsk: true, at: 1), 180)
        XCTAssertEqual(timedOut.considerTheAsk(wallsToSee: [180, 270], mayStartAnAsk: true, at: 7.1), 270, "after the first's 6 s")
    }

    /// m3: at most once per visit: a check that may not start an ask (one was asked on this visit already) doesn't.
    func testTheAskIsMadeAtMostOncePerVisit() {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 0), at: 0.5, stamp: stamp)
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [180], mayStartAnAsk: false, at: 1))
        XCTAssertFalse(attempt.waitsForTheOtherWall(at: 1.5))
    }

    /// The ask goes through task 120's steady line: it waits its turn like any other line, and the source's own line
    /// never shows it before the hold.
    func testTheAskGoesThroughTheSteadyLine() {
        var line = PositionCheckLine()
        XCTAssertEqual(line.observe(isChecking: true, request: .toLookAround, at: 0), WorldFrameTexts.lookAroundSlowly)
        XCTAssertEqual(line.observe(isChecking: true, request: .toSeeTheWallBehind, at: 1), WorldFrameTexts.lookAroundSlowly, "the hold first")
        let ask = WorldFrameTexts.verifyingMessage(asking: .toSeeTheWallBehind)
        XCTAssertEqual(line.observe(isChecking: true, request: .toSeeTheWallBehind, at: 2.6), ask)
        XCTAssertEqual(line.observe(isChecking: true, request: .toHoldOnThatWall, at: 3), ask, "a new direction waits its hold too")
        XCTAssertEqual(line.observe(isChecking: true, request: .toHoldOnThatWall, at: 5.2), WorldFrameTexts.verifyingMessage(asking: .toHoldOnThatWall))
        XCTAssertEqual(PositionCheckLine.sourceLine(ask), WorldFrameTexts.checkingTheWalls)
    }

    // MARK: - m1: the old rooms' one estimate

    /// The estimate of a room scanned before this build is marked done only once it was used, so a frame change during its
    /// wait doesn't cost the check its one estimate.
    func testTheOneEstimateOfAnOldRoomIsMarkedDoneOnlyAfterItRan() {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 0), at: 0.5, stamp: stamp)
        func now(_ time: TimeInterval) -> Bool {
            attempt.estimatesNow(isEnabled: true, scanFrameIsKnown: false, isComeBackCheck: true, poseSettled: true, sampledWhileSettling: true, at: time)
        }
        XCTAssertTrue(now(1))
        XCTAssertTrue(now(1.5), "the first was thrown away (the frame changed), so it runs again")
        attempt.markEstimatedOnce()
        XCTAssertFalse(now(2))
    }
}
