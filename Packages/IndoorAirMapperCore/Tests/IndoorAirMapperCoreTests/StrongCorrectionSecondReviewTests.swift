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

    private func west(_ count: Int, x: Float, noise: inout Noise) -> [ScanAlignmentSample] {
        (0..<count).map { _ in
            ScanAlignmentSample(position: SIMD3(x + noise.normal(0.008), noise.uniform(0.4, 2.2), noise.uniform(0.5, 3.0)), normal: SIMD3(1, 0, 0), source: .depth)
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
    /// wall in view. Only that wall holds the axis (the third review's rule), so it is weak: not applied.
    func testAnOffsetDeeperThanABookcaseIsNotUndershot() {
        var noise = Noise(state: 54)
        let samples = east(100, x: 5.10, z: 1.6...3.0, y: 0.3...1.8, noise: &noise)
            + east(45, x: 5.20, z: 1.6...3.0, y: 1.9...2.4, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let found = proposal(samples, in: room())
        XCTAssertNil(found.decision.correction, found.recordLine)
    }

    /// Third review: a wall seen wholly behind its place (a real offset, or a recess the model flattened) is not proof
    /// alone; with the wall opposite in view too, a real offset is kept.
    func testAWallSeenWhollyBehindItsPlaceNeedsTheWallOppositeToo() throws {
        var noise = Noise(state: 55)
        let alone = east(150, x: 5.08, z: 1.6...3.2, y: 0.4...2.2, noise: &noise) + north(150, noise: &noise) + floor(150, noise: &noise)
        let weak = proposal(alone, in: room())
        XCTAssertNil(weak.decision.correction, weak.recordLine)
        XCTAssertEqual(ComeBackCorrection.wallsToSee(weak, geometry: room(), camera: SIMD3(2.5, 1.3, 1.5)).map { Int($0.rounded()) }, [180])
        let both = alone + west(120, x: 0.08, noise: &noise)
        let found = proposal(both, in: room())
        let correction = try XCTUnwrap(found.decision.correction, found.recordLine)
        XCTAssertEqual(correction.shift.x, -0.08, accuracy: 0.01)
    }

    /// A recess, a bay or a glass wall the model drew flat, all of that wall that is in view 15 cm behind the plane:
    /// alone it is one wall (asked for the other); with the wall opposite in view the two don't agree. Never applied.
    func testARecessOrGlassWallTheModelFlattenedNeverMovesTheRoom() {
        var noise = Noise(state: 58)
        for depth: Float in [0.08, 0.15] {
            let corner = east(150, x: 5 + depth, z: 1.6...3.2, y: 0.4...2.2, noise: &noise) + north(150, noise: &noise) + floor(150, noise: &noise)
            XCTAssertNil(proposal(corner, in: room()).decision.correction, "\(depth) alone")
            let withTheOpposite = corner + west(120, x: 0, noise: &noise)
            XCTAssertNil(proposal(withTheOpposite, in: room()).decision.correction, "\(depth) with the wall opposite")
        }
    }

    /// The room model 1.5 cm narrower than the room along x (RoomPlan places walls to 1 or 2 cm), and a right 6 cm
    /// correction seen with both walls: each wall's median lies 0.75 cm off its plane, so it is kept.
    func testARoomModelANarrowerThanTheRoomStillKeepsARightCorrection() throws {
        var noise = Noise(state: 59)
        // In the frame of the scan the walls lie at -0.0075 and 5.0075; the session is 6 cm off along x.
        let truth = east(150, x: 5.0075, z: 1.6...3.2, y: 0.4...2.2, noise: &noise) + west(150, x: -0.0075, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        let live = truth.map { sample -> ScanAlignmentSample in
            var moved = sample
            moved.position.x += 0.06
            return moved
        }
        let found = proposal(live, in: room())
        let correction = try XCTUnwrap(found.decision.correction, found.recordLine)
        XCTAssertEqual(correction.shift.x, -0.06, accuracy: 0.01)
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

    /// Third review M2: a right 4 cm correction, then 400 samples of the wall opposite lying 1.5 cm behind it with 1 cm of
    /// noise (a model 1.5 cm narrower): its median isn't clearly behind, so its tail never takes the correction back.
    func testANoiseTailOnTheOppositeWallDoesNotTakeARightCorrectionBack() {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(0.04, 0, 0, 1)
        let right = FrameCorrection(transform: transform, yawDegrees: 0, shift: SIMD3(0.04, 0, 0), matchedWallSamples: 200,
                                    residualMeters: 0.008, shareWithinResidualLimit: 0.97, wallSamplesPerDirection: [100, 100])
        var noise = Noise(state: 60)
        let samples = (0..<400).map { _ in
            ScanAlignmentSample(position: SIMD3(-0.015 + noise.normal(0.01), noise.uniform(0.4, 2.2), noise.uniform(0.5, 3.0)), normal: SIMD3(1, 0, 0), source: .depth)
        }
        let vote = ComeBackCorrection.vote(samples: samples, correction: right, samplesAreInTheCorrectedFrame: true, geometry: room())
        XCTAssertNotEqual(vote.verdict, .againstTheCorrection, vote.text)
    }

    /// Third review: the ask is only for a wall the depth sensor can reach from where the camera is (5 m); beyond it,
    /// no ask (and nothing applied).
    func testTheAskIsOnlyForAWallWithinTheSensorsReach() {
        let long = MadeUpRooms.rectangle(width: 12, depth: 3.5)
        let weak = ComeBackCorrection.Proposal(
            estimate: .notNeeded, evidence: ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (...)", wallsToSee: [180]),
            decision: .none(.weakEvidence, detail: ""), keptOnItsOwnEvidence: false, recordLine: ""
        )
        // The wall facing 180 is at x = 12 here; the one to see lies the way it faces, the wall at x = 0.
        XCTAssertEqual(ComeBackCorrection.wallsToSee(weak, geometry: long, camera: SIMD3(3, 1.3, 1.7)), [180], "3 m away")
        XCTAssertEqual(ComeBackCorrection.wallsToSee(weak, geometry: long, camera: SIMD3(9, 1.3, 1.7)), [], "9 m away")
        XCTAssertEqual(ComeBackCorrection.wallsToSee(weak, geometry: long, camera: nil), [180], "unknown: asked")
    }

    /// Third review m3: openings leave the match list, so wall samples beside a door whose plane lies a little nearer
    /// than the wall's still count (only those in the door and its margin are left out).
    func testWallSamplesBesideADoorStillCount() throws {
        var noise = Noise(state: 61)
        var door = opening(.door, z: 2.0, width: 0.9, bottom: 0, top: 2.05)
        var matrix = door.transform.simdMatrix
        // The door's plane 2 cm behind the wall's, so samples just behind the wall lie nearer to it.
        matrix.columns.3.x = 5.02
        door.transform = try SpatialTransform(validating: matrix)
        let beside = east(80, x: 5.06, z: 1.0...1.85, y: 0.4...2.2, noise: &noise)
        let samples = beside + west(80, x: 0.06, noise: &noise) + north(150, noise: &noise) + floor(150, noise: &noise)
        let correction = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: samples, geometry: room(openings: [door])).proposedCorrection)
        let east = try XCTUnwrap(correction.facingSupport.first { Int($0.degrees.rounded()) == 180 })
        XCTAssertEqual(east.samples, 80)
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
        XCTAssertEqual(try XCTUnwrap(attempt.considerTheAsk(wallsToSee: [180], asksLeft: 2, at: 1)), 180)
        XCTAssertEqual(attempt.request(for: suspect, at: 1), .toSeeTheWallBehind)
        attempt.add(batch(heading: 90), at: 1.5, stamp: stamp)
        XCTAssertEqual(attempt.request(for: suspect, at: 1.5), .toSeeTheWallOnTheRight)
        attempt.add(batch(heading: 175), at: 2, stamp: stamp)
        XCTAssertEqual(attempt.request(for: suspect, at: 2), .toHoldOnThatWall)
        // Fourth review m3: it stays until the look's estimate decides, at most two looks past its 6 s.
        XCTAssertNotEqual(attempt.request(for: suspect, at: 8.1), .toHoldOnThatWall, "after its 6 s and the two looks, the ordinary line")
    }

    /// m2: both axes rest on one wall each: after the first wall (seen, or its 6 s over), the second, with 6 s of its own.
    func testTwoOneSidedAxesAskForOneWallAfterTheOther() throws {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 45), at: 0.5, stamp: stamp)
        XCTAssertEqual(attempt.considerTheAsk(wallsToSee: [180, 270], asksLeft: 2, at: 1), 180)
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [180, 270], asksLeft: 2, at: 2), "the first ask goes on")
        // The wall at x = 0 seen: only the other axis rests on one wall now.
        XCTAssertEqual(attempt.considerTheAsk(wallsToSee: [270], asksLeft: 2, at: 3), 270)
        XCTAssertTrue(attempt.waitsForTheOtherWall(at: 8.9))
        XCTAssertFalse(attempt.waitsForTheOtherWall(at: 9.1))
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [270], asksLeft: 2, at: 9.1), "each wall is asked for once")

        var timedOut = FrameVerificationAttempt(at: 0, stamp: stamp)
        timedOut.add(batch(heading: 45), at: 0.5, stamp: stamp)
        XCTAssertEqual(timedOut.considerTheAsk(wallsToSee: [180, 270], asksLeft: 2, at: 1), 180)
        XCTAssertEqual(timedOut.considerTheAsk(wallsToSee: [180, 270], asksLeft: 2, at: 7.1), 270, "after the first's 6 s")
    }

    /// m3 and the fourth review's m2: at most two asks per visit; a check with none left doesn't ask.
    func testTheAskIsMadeAtMostOncePerVisit() {
        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 0), at: 0.5, stamp: stamp)
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [180], asksLeft: 0, at: 1))
        XCTAssertFalse(attempt.waitsForTheOtherWall(at: 1.5))
    }

    /// The ask goes through task 120's steady line. Third review S1: it shows at once (its 6 s count from then) and
    /// leaves at once when it ends; within it, a new direction keeps the hold.
    func testTheAskGoesThroughTheSteadyLine() {
        var line = PositionCheckLine()
        XCTAssertEqual(line.observe(isChecking: true, request: .toLookAround, at: 0), WorldFrameTexts.lookAroundSlowly)
        let ask = WorldFrameTexts.verifyingMessage(asking: .toSeeTheWallBehind)
        XCTAssertEqual(line.observe(isChecking: true, request: .toSeeTheWallBehind, at: 1), ask, "at once")
        XCTAssertEqual(line.observe(isChecking: true, request: .toHoldOnThatWall, at: 2), ask, "a new direction waits its hold")
        XCTAssertEqual(line.observe(isChecking: true, request: .toHoldOnThatWall, at: 3.6), WorldFrameTexts.verifyingMessage(asking: .toHoldOnThatWall))
        XCTAssertEqual(line.observe(isChecking: true, request: .toLookAround, at: 4), WorldFrameTexts.lookAroundSlowly, "and leaves at once")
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
        XCTAssertTrue(now(1.5))
        XCTAssertTrue(now(2), "the first was thrown away (the frame changed), so it runs again")
        attempt.markEstimatedOnce()
        XCTAssertFalse(now(2.5))
        // Third review m4: after a restart (a frame change), it waits for the check's shortest time of samples again, so
        // one look's batch never spends the one estimate.
        var restarted = FrameVerificationAttempt(at: 0, stamp: stamp)
        restarted.add(batch(heading: 0), at: 0.5, stamp: stamp)
        restarted.add(batch(heading: 0), at: 3, stamp: FrameStamp(scanGeneration: 1, verificationEpoch: 1, disturbance: 1))
        XCTAssertFalse(restarted.estimatesNow(isEnabled: true, scanFrameIsKnown: false, isComeBackCheck: true, poseSettled: true,
                                              sampledWhileSettling: true, at: 3.5))
        XCTAssertTrue(restarted.estimatesNow(isEnabled: true, scanFrameIsKnown: false, isComeBackCheck: true, poseSettled: true,
                                             sampledWhileSettling: true, at: 4.5))
    }

    // MARK: - The fourth review

    /// S1: furniture 8 cm deep on one wall and a recess 8 cm deep the model drew flat on the opposite wall both say
    /// "shift 8 cm". Where any of the real wall shows above or beside the furniture (a quarter of that wall's samples
    /// here), those samples lie well behind the fitted wall, which refuses it. At 8 and 25 cm.
    func testFurnitureOnOneWallAndARecessOfTheSameDepthOnTheOtherAreRefused() {
        for depth: Float in [0.08, 0.25] {
            var noise = Noise(state: 62)
            let samples = west(80, x: depth, noise: &noise) + west(30, x: 0, noise: &noise)
                + east(110, x: 5 + depth, z: 1.6...3.2, y: 0.4...2.2, noise: &noise)
                + north(150, noise: &noise) + floor(150, noise: &noise)
            let found = proposal(samples, in: room())
            XCTAssertNil(found.decision.correction, "\(depth): \(found.recordLine)")
        }
    }

    /// The known limit (docs/AR-SESSION-RULES.md): a wardrobe over the whole of one wall in view facing a recess of the same
    /// depth on the other fits as a shift, and nothing in view can tell. Recorded here so a change shows.
    func testKnownLimitAWardrobeOverAWholeWallFacingARecessOfTheSameDepth() {
        var noise = Noise(state: 63)
        let samples = west(110, x: 0.08, noise: &noise) + east(110, x: 5.08, z: 1.6...3.2, y: 0.4...2.2, noise: &noise)
            + north(150, noise: &noise) + floor(150, noise: &noise)
        XCTAssertNotNil(proposal(samples, in: room()).decision.correction, "the known limit")
    }

    /// The guard, as a veto: a wall with 40 or more samples, or a quarter of them, more than 5 cm behind the fitted wall
    /// is not held.
    func testSamplesWellBehindTheFittedWallRefuseItsAxis() {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(-0.08, 0, 0, 1)
        var correction = FrameCorrection(transform: transform, yawDegrees: 0, shift: SIMD3(-0.08, 0, 0), matchedWallSamples: 300,
                                         residualMeters: 0.008, shareWithinResidualLimit: 0.9, wallSamplesPerDirection: [200, 100])
        let both = [FacingSupport(degrees: 0, samples: 100, medianAfter: 0), FacingSupport(degrees: 180, samples: 100, medianAfter: 0),
                    FacingSupport(degrees: 270, samples: 100, medianAfter: 0)]
        correction.facingSupport = both
        XCTAssertTrue(ComeBackCorrection.unheldAxes(of: correction).isEmpty)
        correction.facingSupport[0].behindAfter = 40
        XCTAssertTrue(ComeBackCorrection.unheldAxes(of: correction).contains { $0.line.contains("40 samples lie more than 5 cm behind the wall facing 0") })
        correction.facingSupport[0].behindAfter = 25
        correction.facingSupport[0].samples = 100
        XCTAssertFalse(ComeBackCorrection.unheldAxes(of: correction).isEmpty, "a quarter of its samples")
        correction.facingSupport[0].behindAfter = 24
        XCTAssertTrue(ComeBackCorrection.unheldAxes(of: correction).isEmpty)
    }

    /// S2: where nothing is asked although the evidence is weak, one line says why: no wall that way in the model, the
    /// nearest wall that way out of reach, or both walls of the axis in view but disagreeing.
    func testWhyNothingIsAskedIsSaid() {
        let weak = ComeBackCorrection.Proposal(
            estimate: .notNeeded, evidence: ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (...)", wallsToSee: [180]),
            decision: .none(.weakEvidence, detail: ""), keptOnItsOwnEvidence: false, recordLine: ""
        )
        let long = MadeUpRooms.rectangle(width: 12, depth: 3.5)
        let far = ComeBackCorrection.whyNothingIsAsked(weak, geometry: long, camera: SIMD3(9, 1.3, 1.7))
        XCTAssertTrue(far?.contains("the nearest wall that way is 9.0 m away, beyond 5 m") == true, far ?? "nil")
        // A room with no wall facing back that way (an open side).
        var open = room()
        open.surfaces.removeAll { $0.kind == .wall && abs($0.worldNormal.x - 1) < 0.01 }
        let missing = ComeBackCorrection.whyNothingIsAsked(weak, geometry: open, camera: SIMD3(2.5, 1.3, 1.7))
        XCTAssertTrue(missing?.contains("no wall that way in the room model") == true, missing ?? "nil")
        let twoSided = ComeBackCorrection.Proposal(
            estimate: .notNeeded,
            evidence: ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (the walls facing 0 and 180 don't agree on the shift (...))"),
            decision: .none(.weakEvidence, detail: ""), keptOnItsOwnEvidence: false, recordLine: ""
        )
        let both = ComeBackCorrection.whyNothingIsAsked(twoSided, geometry: room(), camera: SIMD3(2.5, 1.3, 1.7))
        XCTAssertTrue(both?.contains("both walls of that way are in view and don't agree") == true, both ?? "nil")
        XCTAssertNil(ComeBackCorrection.whyNothingIsAsked(weak, geometry: room(), camera: SIMD3(2.5, 1.3, 1.7)), "asked: nothing to say")
    }

    /// m1: a wall with the room on both sides of it (an L's inner corner, a partition) counts in the reach test.
    func testAWallWithTheRoomOnBothSidesCountsInTheReachTest() {
        var long = MadeUpRooms.rectangle(width: 12, depth: 3.5)
        // A partition at x = 6, its stored normal pointing away from a camera at x = 9.
        long.surfaces.append(MadeUpRooms.wall(SIMD2(6, 1.0), SIMD2(6, 2.5)))
        let weak = ComeBackCorrection.Proposal(
            estimate: .notNeeded, evidence: ComeBackCorrection.Evidence(isStrong: false, text: "evidence=weak (...)", wallsToSee: [180]),
            decision: .none(.weakEvidence, detail: ""), keptOnItsOwnEvidence: false, recordLine: ""
        )
        XCTAssertEqual(ComeBackCorrection.wallsToSee(weak, geometry: long, camera: SIMD3(9, 1.3, 1.7)).count, 1)
    }

    /// m3: the second ask shows at once (a new ask number) with its full 6 s, and between the two the ask stays on the
    /// line until the look's estimate has decided, so "Look around slowly" never flickers in between.
    func testTheSecondAskShowsAtOnceWithNoFlicker() throws {
        var line = PositionCheckLine()
        _ = line.observe(isChecking: true, request: .toSeeTheWallBehind, askNumber: 1, at: 0)
        XCTAssertEqual(line.observe(isChecking: true, request: .toHoldOnThatWall, askNumber: 1, at: 5), WorldFrameTexts.verifyingMessage(asking: .toHoldOnThatWall))
        XCTAssertEqual(line.observe(isChecking: true, request: .toSeeTheWallOnTheLeft, askNumber: 2, at: 6.1),
                       WorldFrameTexts.verifyingMessage(asking: .toSeeTheWallOnTheLeft), "the new ask at once, though the hold line showed 1.1 s ago")

        var attempt = FrameVerificationAttempt(at: 0, stamp: stamp)
        attempt.add(batch(heading: 45), at: 0.5, stamp: stamp)
        XCTAssertEqual(attempt.considerTheAsk(wallsToSee: [180, 270], asksLeft: 2, at: 1), 180)
        // The look at 7.1: the request is published before the estimate decides; the first ask still shows.
        XCTAssertNotNil(attempt.request(for: suspect, at: 7.1).map(\.isTheAskForTheOtherWall))
        XCTAssertEqual(attempt.request(for: suspect, at: 7.1)?.isTheAskForTheOtherWall, true)
        XCTAssertEqual(attempt.considerTheAsk(wallsToSee: [180, 270], asksLeft: 1, at: 7.1), 270)
        XCTAssertTrue(attempt.waitsForTheOtherWall(at: 13.0), "its full 6 s from 7.1")
        // With no wall left, the ask closes at once.
        XCTAssertNil(attempt.considerTheAsk(wallsToSee: [180, 270], asksLeft: 0, at: 13.2))
        XCTAssertNotEqual(attempt.request(for: suspect, at: 13.2)?.isTheAskForTheOtherWall, true)
    }

    /// m5: the opening test follows the camera's ray: a sample seen at an angle through a door, 50 cm behind the wall,
    /// lands beside the door when projected straight, but its ray crosses the wall inside the door: left out.
    func testASampleSeenThroughADoorAtAnAngleIsLeftOut() throws {
        var noise = Noise(state: 64)
        let door = opening(.door, z: 2.0, width: 0.9, bottom: 0, top: 2.05)
        let camera = SIMD3<Float>(4.0, 1.0, 1.0)
        let through = (0..<30).map { _ -> ScanAlignmentSample in
            let height = noise.uniform(0.5, 1.5)
            return ScanAlignmentSample(position: SIMD3(5.5, height, 3.175), normal: SIMD3(-1, 0, 0), source: .depth, viewpoint: SIMD3(camera.x, height, camera.z))
        }
        let wall = east(80, x: 5.06, z: 0.3...1.8, y: 0.4...2.2, noise: &noise)
        let samples = wall + through + west(80, x: 0.06, noise: &noise) + north(150, noise: &noise) + floor(150, noise: &noise)
        let correction = try XCTUnwrap(FrameCorrectionEstimator.estimate(samples: samples, geometry: room(openings: [door])).proposedCorrection)
        let eastWall = try XCTUnwrap(correction.facingSupport.first { Int($0.degrees.rounded()) == 180 })
        XCTAssertEqual(eastWall.samples, 80)
    }
}
