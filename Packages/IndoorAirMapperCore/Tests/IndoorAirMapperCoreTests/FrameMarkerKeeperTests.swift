import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 114: the come back correction and the marker keeper agree.
///
/// Found on the owner's iPad with build 99 (flight log of 2026-11-26, 21:38:39 to 21:38:56): the come back correction
/// moved the origin by 0.111 m and -0.94 degrees, the position check started over three times, the keeper put the
/// origin back by 0.110 m, and the correction was taken back after 10 s by moving the origin by its inverse. A take-back
/// that moves by the inverse lands where it should only when nothing else moved the origin meanwhile.
///
/// The session of these tests does what Apple documents for `setWorldOrigin(relativeTransform:)`, as in
/// `WorldOriginChangeTests`: a point with the numbers p in the frame of now has the numbers inverse(M) * p afterwards.
/// The marker is an anchor, fixed in the room.
final class FrameMarkerKeeperTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)

    private struct FakeSession {
        /// From where things are in the saved map to the numbers the session reports.
        var reportedFromMap = matrix_identity_float4x4

        /// The marker of the map sits on the origin of the map.
        var markerReading: simd_float4x4 { reportedFromMap }

        func reported(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let moved = reportedFromMap * SIMD4<Float>(point, 1)
            return SIMD3(moved.x, moved.y, moved.z)
        }

        mutating func setWorldOrigin(relativeTransform: simd_float4x4) {
            reportedFromMap = relativeTransform.inverse * reportedFromMap
        }

        /// ARKit lines its frame up with the saved map again, and the origin the app set is gone (the camera jump of
        /// 0.155 m at 21:38:48.808, before the keeper's reading at 21:38:50.320).
        mutating func pullsTheFrameBackOntoItsMap() {
            reportedFromMap = matrix_identity_float4x4
        }

        /// ARKit refines its map a little: the frame drifts by `change`.
        mutating func drifts(by change: simd_float4x4) {
            reportedFromMap = change * reportedFromMap
        }
    }

    /// Points in the room, where the walls and the floor of a room of 5 by 4 m are.
    private let pointsInTheRoom: [SIMD3<Float>] = [
        SIMD3(0, 0, 0), SIMD3(2.5, 0, -2), SIMD3(-2.5, 1.2, 1.5), SIMD3(2.4, 2.4, 2), SIMD3(0.4, 0.93, -2.9),
    ]

    private func turn(_ degrees: Float, shift: SIMD3<Float>) -> simd_float4x4 {
        var matrix = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(shift, 1)
        return matrix
    }

    /// The correction of 21:38:43.882: "shift=0.111 m (x=0.080 y=-0.032 z=0.071) turn=-0.94 degrees". The origin
    /// moves by 0.110 m with it, the size the keeper read at 21:38:50.320.
    private func correctionOfTheLog() -> FrameCorrection {
        let shift = SIMD3<Float>(0.080, -0.032, 0.071)
        return FrameCorrection(
            transform: turn(-0.94, shift: simd_normalize(shift) * 0.1101), yawDegrees: -0.94, shift: shift,
            matchedWallSamples: 195, residualMeters: 0.013, shareWithinResidualLimit: 0.9
        )
    }

    private func largestDifference(_ a: FakeSession, _ b: FakeSession) -> Float {
        pointsInTheRoom.map { simd_distance(a.reported($0), b.reported($0)) }.max() ?? .infinity
    }

    /// The keeper reads the marker, and when the state machine says so, moves the origin as it says.
    @discardableResult
    private func keeperReads(_ session: inout FakeSession, _ keeper: FrameMarkerKeeper, _ machine: inout WorldFrameStateMachine,
                             at time: TimeInterval, cameraJumped: Bool = false) throws -> WorldFrameAction {
        let deviation = try XCTUnwrap(keeper.deviation(markerReads: session.markerReading))
        let action = machine.handle(.markerRead(deviation: deviation, cameraJumped: cameraJumped), at: time)
        if action == .correctOrigin {
            session.setWorldOrigin(relativeTransform: keeper.putBack(markerReads: session.markerReading))
        }
        return action
    }

    /// The machine of a come back whose room was found, after its 15 steady readings: unverified.
    private func machineOfAComeBack() -> WorldFrameStateMachine {
        var machine = WorldFrameStateMachine()
        machine.handle(.cameBackFromTheSavedMap, at: 41.603)
        var time = 41.61
        for _ in 0..<WorldFrameConstants.requiredStableReadings {
            machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: time)
            time += 0.015
        }
        XCTAssertEqual(machine.state, .unverified)
        return machine
    }

    // MARK: - The keeper as before

    func testAFreshKeeperKeepsTheMarkerOnTheOrigin() throws {
        let keeper = FrameMarkerKeeper()
        let reading = turn(2, shift: SIMD3(0.04, 0, -0.01))
        XCTAssertEqual(keeper.putBack(markerReads: reading), WorldOriginChange.ontoTheMarker(at: reading))
        XCTAssertEqual(keeper.deviation(markerReads: reading), WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: reading))
        XCTAssertEqual(keeper.deviation(markerReads: matrix_identity_float4x4), WorldFrameDeviation(positionMeters: 0, yawDegrees: 0))
        XCTAssertNil(keeper.inForce)
        XCTAssertNil(keeper.takingBack(markerReads: reading), "nothing to take back")
    }

    // MARK: - The correction and the keeper

    func testTheKeeperNeverPutsTheOriginBackOverTheCorrection() throws {
        var session = FakeSession()
        let keeper = try XCTUnwrap(FrameMarkerKeeper().applying(correctionOfTheLog(), markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: keeper.change)
        // A keeper that still expects the marker on the origin sees it 0.110 m off, and would undo the correction.
        let asBefore = try XCTUnwrap(FrameMarkerKeeper().deviation(markerReads: session.markerReading))
        XCTAssertEqual(asBefore.positionMeters, 0.110, accuracy: 0.002)
        XCTAssertTrue(asBefore.isAboveHeldTrigger)
        // The keeper of task 114 expects it where the correction put it.
        let now = try XCTUnwrap(keeper.keeper.deviation(markerReads: session.markerReading))
        XCTAssertLessThan(now.positionMeters, 0.0001)
        XCTAssertLessThan(now.yawDegrees, 0.001)
        XCTAssertEqual(keeper.keeper.inForce?.correction, correctionOfTheLog())
    }

    /// The sequence of the build 99 log, 21:38:41.603 to 21:38:53.995, step by step.
    func testTheSequenceOfTheBuild99Log() throws {
        var session = FakeSession()
        var machine = machineOfAComeBack()
        var keeper = FrameMarkerKeeper()
        let frameBefore = session

        // 21:38:43.882 the come back correction is applied.
        let applied = try XCTUnwrap(keeper.applying(correctionOfTheLog(), markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: applied.change)
        keeper = applied.keeper
        machine.handle(.framePutBack, at: 43.882)
        let corrected = session
        XCTAssertGreaterThan(largestDifference(corrected, frameBefore), 0.1, "the correction moved the frame")

        // 21:38:44.178 to 21:38:48.8: the keeper reads the marker ten times a second and leaves the origin alone.
        var time = 44.178
        while time < 48.8 {
            XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: time), WorldFrameAction.none)
            time += 0.1
        }
        XCTAssertLessThan(largestDifference(session, corrected), 0.0001)

        // 21:38:48.808 ARKit lines its frame up with the saved map again: the camera jump of 0.155 m.
        session.pullsTheFrameBackOntoItsMap()
        XCTAssertLessThan(largestDifference(session, frameBefore), 0.0001)

        // 21:38:50.320 the keeper reads the marker off by the size of the correction ("was 0.110149026 m and
        // 0.88848937 degrees off") and puts the corrected origin back, not the origin of the map.
        let reading = try XCTUnwrap(keeper.deviation(markerReads: session.markerReading))
        XCTAssertEqual(reading.positionMeters, 0.110, accuracy: 0.002)
        XCTAssertEqual(reading.yawDegrees, 0.9, accuracy: 0.1)
        XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: 50.320), .correctOrigin)
        XCTAssertLessThan(largestDifference(session, corrected), 0.0001, "the keeper put the correction back")
        // The heights the check measured in the corrected frame are the heights again, so a floor shift from a
        // check that passed still fits.
        XCTAssertEqual(session.reported(SIMD3(0.4, 0.93, -2.9)).y, corrected.reported(SIMD3(0.4, 0.93, -2.9)).y, accuracy: 0.0001)

        // 21:38:53.995 the correction is taken back: exactly the frame before it.
        let takenBack = try XCTUnwrap(keeper.takingBack(markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: takenBack.change)
        keeper = takenBack.keeper
        XCTAssertLessThan(largestDifference(session, frameBefore), 0.0005)
        XCTAssertNil(keeper.inForce)
        XCTAssertEqual(keeper.expected, matrix_identity_float4x4)
        // From then on the keeper keeps the marker on the origin, as before the correction.
        XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: 54.3), WorldFrameAction.none)
        XCTAssertLessThan(largestDifference(session, frameBefore), 0.0005)
    }

    func testATakeBackBeforeTheKeeperPutTheCorrectionBackStillLandsOnTheFrameBefore() throws {
        var session = FakeSession()
        let frameBefore = session
        let correction = correctionOfTheLog()
        let applied = try XCTUnwrap(FrameMarkerKeeper().applying(correction, markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: applied.change)
        session.pullsTheFrameBackOntoItsMap()

        // Moving by the inverse of the correction (task 110) lands 0.11 m the other way.
        var byTheInverse = session
        byTheInverse.setWorldOrigin(relativeTransform: WorldOriginChange.takingBack(correction))
        XCTAssertGreaterThan(largestDifference(byTheInverse, frameBefore), 0.1)

        let takenBack = try XCTUnwrap(applied.keeper.takingBack(markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: takenBack.change)
        XCTAssertLessThan(largestDifference(session, frameBefore), 0.0005)
    }

    func testATakeBackAfterTheMapDriftedAndTheKeeperPutItBackLandsOnTheFrameBefore() throws {
        var session = FakeSession()
        var machine = machineOfAComeBack()
        let frameBefore = session
        let applied = try XCTUnwrap(FrameMarkerKeeper().applying(correctionOfTheLog(), markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: applied.change)
        session.drifts(by: turn(0.7, shift: SIMD3(0.035, 0.01, -0.02)))
        XCTAssertEqual(try keeperReads(&session, applied.keeper, &machine, at: 46), .correctOrigin)
        let takenBack = try XCTUnwrap(applied.keeper.takingBack(markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: takenBack.change)
        XCTAssertLessThan(largestDifference(session, frameBefore), 0.0005)
    }

    func testWithoutAReadingTheTakeBackMovesByTheInverseOfTheCorrection() throws {
        // The marker can't be read at that moment (tracking not normal): the keeper's own numbers stand in for it.
        let correction = correctionOfTheLog()
        let applied = try XCTUnwrap(FrameMarkerKeeper().applying(correction, markerReads: nil))
        XCTAssertEqual(applied.change, WorldOriginChange.applying(correction))
        let takenBack = try XCTUnwrap(applied.keeper.takingBack(markerReads: nil))
        let difference = takenBack.change - WorldOriginChange.takingBack(correction)
        XCTAssertLessThan([difference.columns.0, difference.columns.1, difference.columns.2, difference.columns.3]
            .map { simd_length($0) }.max() ?? 1, 0.0001)
    }

    func testTheTakeBackGoesToWhereTheMarkerReadTheMomentBefore() throws {
        // The keeper leaves an offset under its trigger alone; the take-back returns to that frame, not to the origin.
        var session = FakeSession()
        session.drifts(by: turn(0.2, shift: SIMD3(0.01, 0, 0.005)))
        let frameBefore = session
        let applied = try XCTUnwrap(FrameMarkerKeeper().applying(correctionOfTheLog(), markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: applied.change)
        XCTAssertLessThan(try XCTUnwrap(applied.keeper.deviation(markerReads: session.markerReading)).positionMeters, 0.0001)
        let takenBack = try XCTUnwrap(applied.keeper.takingBack(markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: takenBack.change)
        XCTAssertLessThan(largestDifference(session, frameBefore), 0.0005)
        XCTAssertEqual(takenBack.keeper.expected, matrix_identity_float4x4, "the keeper expects what it expected before")
    }

    func testAConfirmedCorrectionStaysWithTheKeeper() throws {
        var session = FakeSession()
        var machine = machineOfAComeBack()
        var keeper = try XCTUnwrap(FrameMarkerKeeper().applying(correctionOfTheLog(), markerReads: session.markerReading)).keeper
        session.setWorldOrigin(relativeTransform: WorldOriginChange.applying(correctionOfTheLog()))
        let corrected = session
        keeper.confirmed()
        XCTAssertEqual(keeper.inForce?.isConfirmed, true)
        machine.handle(.physicalVerification(passed: true), at: 52)
        XCTAssertEqual(machine.state, .held)
        session.pullsTheFrameBackOntoItsMap()
        XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: 60), .correctOrigin)
        XCTAssertLessThan(largestDifference(session, corrected), 0.0001)
    }

    func testTheSelfTestsKnownShiftIsKept() throws {
        var session = FakeSession()
        var machine = machineOfAComeBack()
        let change = turn(3, shift: SIMD3(0.2, 0, 0))
        let keeper = FrameMarkerKeeper().moving(by: change, markerReads: session.markerReading)
        session.setWorldOrigin(relativeTransform: change)
        let shifted = session
        XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: 45), WorldFrameAction.none)
        XCTAssertLessThan(largestDifference(session, shifted), 0.0001)
        XCTAssertNil(keeper.inForce, "a known shift is no correction to take back")
    }

    // MARK: - The two corners

    func testTheCornersAndTheKeeperDoNotFight() throws {
        // The corners move the origin while the session has no marker; the marker is set on the lined-up origin
        // afterwards, and a fresh keeper keeps it there. A come back correction after the corners works the same.
        var session = FakeSession()
        session.setWorldOrigin(relativeTransform: turn(70, shift: SIMD3(1.2, 0, -0.4)))
        let linedUp = FakeSession(reportedFromMap: matrix_identity_float4x4)
        session = linedUp
        var machine = machineOfAComeBack()
        var keeper = FrameMarkerKeeper()
        XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: 44), WorldFrameAction.none)
        let applied = try XCTUnwrap(keeper.applying(correctionOfTheLog(), markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: applied.change)
        keeper = applied.keeper
        XCTAssertEqual(try keeperReads(&session, keeper, &machine, at: 45), WorldFrameAction.none)
        let takenBack = try XCTUnwrap(keeper.takingBack(markerReads: session.markerReading))
        session.setWorldOrigin(relativeTransform: takenBack.change)
        XCTAssertLessThan(largestDifference(session, linedUp), 0.0005)
    }

    // MARK: - The ledger

    func testATakeBackHeldByTheKeeperIsNeverDroppedWhenTheFrameIsLost() {
        // Task 110 dropped an owed take-back when the frame was lost before the marker was set on the corrected origin.
        // Since task 114 the keeper holds the corrected origin from the move on, so the take-back waits instead.
        var ledger = FrameCorrectionLedger()
        ledger.correctionApplied(correctionOfTheLog(), keptByTheMarkerKeeper: true)
        ledger.mustTakeBack(correctionOfTheLog(), madeInGeneration: ledger.generation)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .lost), .waitForTheSession)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .unverified), .takeBackNow(correctionOfTheLog()))
    }

    // MARK: - The check while the frame changes

    private let first = FrameStamp(scanGeneration: 4, verificationEpoch: 5, disturbance: 1)

    private func stamp(_ disturbance: Int) -> FrameStamp {
        FrameStamp(scanGeneration: 4, verificationEpoch: 5, disturbance: disturbance)
    }

    private func looking(degrees: Float) -> SIMD3<Float> {
        SIMD3<Float>(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180))
    }

    private func batch(lookingDegrees: Float, count: Int = 40) -> DepthSampleBatch {
        DepthSampleBatch(
            status: .sampled,
            samples: (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0), source: .depth) },
            cameraForward: looking(degrees: lookingDegrees)
        )
    }

    private func result(_ verdict: ScanAlignmentVerdict) -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 300, agreeingCount: verdict == .aligned ? 280 : 1, ignoredSampleCount: 0, medianDistanceMeters: 0.02,
            verdict: verdict, floorSampleCount: 70, floorOffsetMeters: 0.01, reason: verdict == .aligned ? nil : .wallsDoNotMatch
        )
    }

    /// The check of the log up to its correction: began at 41.847, sampled while the pose settled, settled at 43.881,
    /// corrected at 43.882 (the correction's own move of the origin is the stamp with disturbance 2).
    private func checkOfTheLogCorrected() -> FrameVerificationAttempt {
        var attempt = FrameVerificationAttempt(at: 41.847, stamp: first)
        attempt.poseSteady(since: 41.85, at: 41.858)
        var time = 41.858
        while time < 43.88 {
            attempt.add(batch(lookingDegrees: Float(time - 41.858) * 10), at: time, stamp: first)
            time += 0.5
        }
        attempt.correctionWasApplied(correctionOfTheLog(), at: 43.882, stamp: stamp(2))
        return attempt
    }

    func testTheCorrectionsOwnMoveOfTheOriginIsNoRestart() {
        var attempt = checkOfTheLogCorrected()
        // The correction's move began a new steady run, and its samples are in the new stamp.
        attempt.poseSteady(since: 43.882, at: 43.9)
        attempt.add(batch(lookingDegrees: 5), at: 44.385, stamp: stamp(2))
        XCTAssertEqual(attempt.restarts, 0, "the log said 'starts over' at 44.385 for the correction's own move")
    }

    /// Review should-fix 2: a restart gives back only the time its thrown-away evidence covered, from the first sample
    /// with a new view to the restart, not a fresh 10 s.
    func testRestartsDuringTheConfirmationGiveBackTheTimeOfTheirEvidence() {
        var attempt = checkOfTheLogCorrected()
        attempt.poseSteady(since: 43.882, at: 43.9)
        // 46.4 to 48.7: new views, 90 degrees from the estimate's.
        var time = 46.408
        while time < 48.8 {
            attempt.add(batch(lookingDegrees: 90), at: time, stamp: stamp(2))
            time += 0.5
        }
        XCTAssertFalse(attempt.samples.isEmpty)
        // 48.808 the camera jump, 50.320 the keeper's put-back: each throws the confirmation's samples away.
        attempt.add(batch(lookingDegrees: 95), at: 48.931, stamp: stamp(3))
        attempt.add(batch(lookingDegrees: 100), at: 50.447, stamp: stamp(4))
        XCTAssertEqual(attempt.restarts, 2)
        // Evidence from 46.408 to the restart at 48.931, and from 48.931 to the restart at 50.447, comes back.
        let givenBack = (48.931 - 46.408) + (50.447 - 48.931)
        let takeBack = 43.882 + FrameVerificationRules.timeLimitSeconds + givenBack
        XCTAssertEqual(takeBack, 57.921, accuracy: 0.001)
        // At 53.995 the correction was taken back in build 99; now it still waits for its views.
        XCTAssertNil(attempt.outcome(of: result(.suspect), at: 53.995))
        XCTAssertNotNil(attempt.pendingCorrection)
        XCTAssertNil(attempt.outcome(of: result(.suspect), at: takeBack - 0.01))
        XCTAssertEqual(attempt.outcome(of: result(.suspect), at: takeBack + 0.01), .correctionTakenBack)
        XCTAssertLessThan(takeBack, 50.447 + FrameVerificationRules.timeLimitSeconds, "sooner than a fresh 10 s")
        // With the views it has after the last restart the correction can be confirmed.
        XCTAssertEqual(attempt.outcome(of: result(.aligned), at: 52.5), .passed)
    }

    func testARestartWithNothingToThrowAwayGivesNoMoreTime() {
        var attempt = checkOfTheLogCorrected()
        attempt.add(batch(lookingDegrees: 5), at: 44.4, stamp: stamp(2))
        XCTAssertTrue(attempt.samples.isEmpty, "the estimate's own views are no new evidence")
        attempt.add(batch(lookingDegrees: 5), at: 49, stamp: stamp(3))
        XCTAssertEqual(attempt.outcome(of: result(.suspect), at: 43.882 + FrameVerificationRules.timeLimitSeconds), .correctionTakenBack)
    }

    /// Review should-fix 2: at most one confirmation's time (10 s) is given back, so a frame that keeps changing ends
    /// the confirmation at most 20 s after the correction.
    func testRestartsGiveBackAtMostTheTimeOfOneConfirmation() {
        var attempt = checkOfTheLogCorrected()
        var time = 44.0
        var disturbance = 2
        var outcome: FrameVerificationOutcome?
        while outcome == nil, time < 120 {
            // New evidence, and every 5 s something moves the frame and throws it away.
            if Int(time * 2) % 10 == 0 { disturbance += 1 }
            attempt.add(batch(lookingDegrees: 120), at: time, stamp: stamp(disturbance))
            outcome = attempt.outcome(of: result(.suspect), at: time)
            time += 0.5
        }
        XCTAssertEqual(outcome, .correctionTakenBack)
        XCTAssertLessThanOrEqual(time, 43.882 + 2 * FrameVerificationRules.timeLimitSeconds + 1)
        XCTAssertGreaterThan(time, 43.882 + FrameVerificationRules.timeLimitSeconds + 5, "the restarts did give time back")
    }

    func testRestartsWhileThePoseSettlesAfterTheCorrectionGiveBackTheTimeOfTheirEvidence() {
        var attempt = checkOfTheLogCorrected()
        attempt.poseSteady(since: 43.882, at: 43.9)
        attempt.add(batch(lookingDegrees: 90), at: 46.5, stamp: stamp(2))
        attempt.add(batch(lookingDegrees: 90), at: 47, stamp: stamp(2))
        // A correction of the origin above the quiet limits begins a new steady run at 48.9.
        attempt.poseSteady(since: 48.9, at: 49)
        XCTAssertTrue(attempt.samples.isEmpty)
        // Evidence from 46.5 to the restart at 49.
        let takeBack = 43.882 + FrameVerificationRules.timeLimitSeconds + (49 - 46.5)
        XCTAssertNil(attempt.outcome(of: result(.suspect), at: takeBack - 0.01))
        XCTAssertEqual(attempt.outcome(of: result(.suspect), at: takeBack + 0.01), .correctionTakenBack)
    }
}
