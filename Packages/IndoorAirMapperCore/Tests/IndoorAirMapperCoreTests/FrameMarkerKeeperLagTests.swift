import XCTest
import simd
@testable import IndoorAirMapperCore

/// Review of task 114, must-fix 1 and should-fix 3: an `ARFrame` is a snapshot, and ARKit needs a few frames to apply a
/// new world origin. Since the marker stays through a correction, the keeper could read the marker from a frame of
/// before the app's own move and make the move a second time. The keeper now skips the frames up to 0.2 s after the
/// app moved the origin, and the correction, the take-back and the self test's shift use the keeper's own numbers
/// there, which are exact right after an app move.
///
/// The session here applies `setWorldOrigin` 0.1 s (six frames) late; the app is the part of `ARSessionManager` that
/// reads the marker, run on the package's rules.
final class FrameMarkerKeeperLagTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)
    private let frameSeconds: TimeInterval = 1.0 / 60

    private struct LaggingSession {
        static let lagSeconds: TimeInterval = 0.1
        var reportedFromMap = matrix_identity_float4x4
        var pending: [(at: TimeInterval, change: simd_float4x4)] = []

        var markerReading: simd_float4x4 { reportedFromMap }

        func reported(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let moved = reportedFromMap * SIMD4<Float>(point, 1)
            return SIMD3(moved.x, moved.y, moved.z)
        }

        mutating func setWorldOrigin(relativeTransform: simd_float4x4, at time: TimeInterval) {
            pending.append((time + Self.lagSeconds, relativeTransform))
        }

        /// A new camera frame at `time`: what ARKit has applied by then.
        mutating func frame(at time: TimeInterval) {
            while let first = pending.first, first.at <= time {
                reportedFromMap = first.change.inverse * reportedFromMap
                pending.removeFirst()
            }
        }

        /// ARKit lines its frame up with the saved map again and drops the origin the app set.
        mutating func pullsTheFrameBackOntoItsMap() {
            reportedFromMap = matrix_identity_float4x4
        }
    }

    /// The marker keeping of `ARSessionManager`, on the package's rules.
    private struct App {
        var keeper = FrameMarkerKeeper()
        var machine = WorldFrameStateMachine()
        var originMovedAtFrameTime: TimeInterval?
        var putBacks = 0
        var lines: [String] = []
        var skipsStaleFrames = true

        func reading(_ session: LaggingSession, at frameTime: TimeInterval) -> simd_float4x4? {
            guard skipsStaleFrames else { return session.markerReading }
            return FrameMarkerKeeper.reading(
                of: session.markerReading, frameTime: frameTime, originMovedAtFrameTime: originMovedAtFrameTime, trackingAllowsReading: true
            )
        }

        mutating func checkWorldFrame(_ session: inout LaggingSession, at frameTime: TimeInterval) {
            // Second review minor 5: the app's own decision (`FrameMarkerKeeper.look`), not a copy of it.
            if skipsStaleFrames,
               FrameMarkerKeeper.look(frameTime: frameTime, originMovedAtFrameTime: originMovedAtFrameTime, trackingAllowsReading: true) == .skip {
                machine.handle(.timePassed, at: frameTime)
                return
            }
            guard let deviation = keeper.deviation(markerReads: session.markerReading) else { return }
            if machine.handle(.markerRead(deviation: deviation, cameraJumped: false), at: frameTime) == .correctOrigin {
                if let line = keeper.putBackRecordLine(markerReads: session.markerReading) { lines.append(line) }
                session.setWorldOrigin(relativeTransform: keeper.putBack(markerReads: session.markerReading), at: frameTime)
                originMovedAtFrameTime = frameTime
                putBacks += 1
            }
        }

        mutating func move(_ session: inout LaggingSession, by change: simd_float4x4, keeper next: FrameMarkerKeeper, at frameTime: TimeInterval) {
            session.setWorldOrigin(relativeTransform: change, at: frameTime)
            keeper = next
            originMovedAtFrameTime = frameTime
            machine.handle(.framePutBack, at: frameTime)
        }
    }

    private func turn(_ degrees: Float, shift: SIMD3<Float>) -> simd_float4x4 {
        var matrix = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(shift, 1)
        return matrix
    }

    private func correctionOfTheLog() -> FrameCorrection {
        let shift = SIMD3<Float>(0.080, -0.032, 0.071)
        return FrameCorrection(
            transform: turn(-0.94, shift: simd_normalize(shift) * 0.1101), yawDegrees: -0.94, shift: shift,
            matchedWallSamples: 195, residualMeters: 0.013, shareWithinResidualLimit: 0.9
        )
    }

    private let pointsInTheRoom: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(2.5, 0, -2), SIMD3(-2.5, 1.2, 1.5), SIMD3(0.4, 0.93, -2.9)]

    private func largestDifference(_ a: LaggingSession, _ b: simd_float4x4) -> Float {
        let other = LaggingSession(reportedFromMap: b)
        return pointsInTheRoom.map { simd_distance(a.reported($0), other.reported($0)) }.max() ?? .infinity
    }

    /// A come back whose room was found, unverified after its 15 steady readings.
    private func appOfAComeBack() -> App {
        var app = App()
        app.machine.handle(.cameBackFromTheSavedMap, at: 41.603)
        var time = 41.61
        for _ in 0..<WorldFrameConstants.requiredStableReadings {
            app.machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: time)
            time += 0.015
        }
        XCTAssertEqual(app.machine.state, .unverified)
        return app
    }

    /// Camera frames at 60 a second from `start` to `end`, the monitor's full reading every 0.1 s.
    private func run(_ app: inout App, _ session: inout LaggingSession, from start: TimeInterval, to end: TimeInterval) {
        var time = start
        var nextReading = start
        while time < end {
            session.frame(at: time)
            if time >= nextReading {
                app.checkWorldFrame(&session, at: time)
                nextReading = time + 0.1
            }
            time += frameSeconds
        }
    }

    // MARK: - The moment

    func testTheKeeperSkipsTheFramesRightAfterTheAppMovedTheOrigin() {
        XCTAssertTrue(FrameMarkerKeeper.isReadable(frameTime: 10, originMovedAtFrameTime: nil))
        XCTAssertFalse(FrameMarkerKeeper.isReadable(frameTime: 10.1, originMovedAtFrameTime: 10))
        XCTAssertFalse(FrameMarkerKeeper.isReadable(frameTime: 10.2, originMovedAtFrameTime: 10))
        XCTAssertTrue(FrameMarkerKeeper.isReadable(frameTime: 10.21, originMovedAtFrameTime: 10))
        XCTAssertEqual(FrameMarkerKeeper.staleSecondsAfterAnOriginMove, FrameVerificationRules.secondsUntilTheMarkerIsSetAnew)
        let marker = turn(1, shift: SIMD3(0.1, 0, 0))
        XCTAssertNil(FrameMarkerKeeper.reading(of: marker, frameTime: 10.1, originMovedAtFrameTime: 10, trackingAllowsReading: true))
        XCTAssertNil(FrameMarkerKeeper.reading(of: marker, frameTime: 11, originMovedAtFrameTime: 10, trackingAllowsReading: false))
        XCTAssertNil(FrameMarkerKeeper.reading(of: nil, frameTime: 11, originMovedAtFrameTime: 10, trackingAllowsReading: true))
        XCTAssertEqual(FrameMarkerKeeper.reading(of: marker, frameTime: 11, originMovedAtFrameTime: 10, trackingAllowsReading: true), marker)
    }

    func testWithoutTheSkipTheKeeperMovesTheCorrectionASecondTime() throws {
        // The fault of the review: the frame of before the move still shows the marker where it was.
        var session = LaggingSession()
        var app = appOfAComeBack()
        app.skipsStaleFrames = false
        let applied = try XCTUnwrap(app.keeper.applying(correctionOfTheLog(), markerReads: session.markerReading))
        app.move(&session, by: applied.change, keeper: applied.keeper, at: 43.882)
        run(&app, &session, from: 43.882, to: 44.5)
        XCTAssertGreaterThanOrEqual(app.putBacks, 1)
    }

    func testNoPutBackAfterACorrectionATakeBackOrAShiftWhileTheSessionLags() throws {
        var session = LaggingSession()
        var app = appOfAComeBack()
        let correction = correctionOfTheLog()

        let applied = try XCTUnwrap(app.keeper.applying(correction, markerReads: app.reading(session, at: 43.882)))
        app.move(&session, by: applied.change, keeper: applied.keeper, at: 43.882)
        run(&app, &session, from: 43.882, to: 46)
        XCTAssertEqual(app.putBacks, 0, "no second move after the correction")
        XCTAssertLessThan(largestDifference(session, correction.transform), 0.0005)

        // A take-back right away: the reading is from the lag window, so the keeper's numbers are used.
        let takeBack = try XCTUnwrap(app.keeper.takeBack(correction, markerReads: app.reading(session, at: 46)))
        XCTAssertFalse(takeBack.byItsInverse)
        app.move(&session, by: takeBack.change, keeper: takeBack.keeper, at: 46)
        run(&app, &session, from: 46, to: 48)
        XCTAssertEqual(app.putBacks, 0, "no second move after the take-back")
        XCTAssertLessThan(largestDifference(session, matrix_identity_float4x4), 0.0005)

        let shift = turn(3, shift: SIMD3(0.2, 0, 0))
        app.move(&session, by: shift, keeper: app.keeper.moving(by: shift, markerReads: app.reading(session, at: 48)), at: 48)
        run(&app, &session, from: 48, to: 50)
        XCTAssertEqual(app.putBacks, 0, "no second move after the self test's shift")
        XCTAssertLessThan(largestDifference(session, shift.inverse), 0.0005)
        XCTAssertEqual(app.machine.state, .unverified)
    }

    /// The build 99 sequence with a session that lags: the correction at 43.882, ARKit's drop at 48.808, the take-back
    /// at 57.921 (the time the confirmation now gets, `FrameMarkerKeeperTests`), far from 5 put-backs in 10 s.
    func testTheBuild99SequenceWithALaggingSessionStaysFarFromTheLimit() throws {
        var session = LaggingSession()
        var app = appOfAComeBack()
        let correction = correctionOfTheLog()
        run(&app, &session, from: 41.9, to: 43.882)

        let applied = try XCTUnwrap(app.keeper.applying(correction, markerReads: app.reading(session, at: 43.882)))
        app.move(&session, by: applied.change, keeper: applied.keeper, at: 43.882)
        run(&app, &session, from: 43.882, to: 48.808)
        session.pullsTheFrameBackOntoItsMap()
        run(&app, &session, from: 48.808, to: 57.921)
        XCTAssertEqual(app.putBacks, 1, "only ARKit's drop is put back")
        XCTAssertLessThan(largestDifference(session, correction.transform), 0.0005)
        XCTAssertEqual(app.lines.count, 1)
        XCTAssertTrue(app.lines[0].contains("so ARKit dropped the corrected origin"), app.lines[0])

        let takeBack = try XCTUnwrap(app.keeper.takeBack(correction, markerReads: app.reading(session, at: 57.921)))
        app.move(&session, by: takeBack.change, keeper: takeBack.keeper, at: 57.921)
        run(&app, &session, from: 57.921, to: 60)
        XCTAssertEqual(app.putBacks, 1)
        XCTAssertEqual(app.machine.state, .unverified, "nowhere near the 5 put-backs in 10 s that lose the frame")
        XCTAssertLessThan(largestDifference(session, matrix_identity_float4x4), 0.0005)
    }

    func testATakeBackRightAfterAKeeperPutBackUsesTheKeepersNumbers() throws {
        // The reading of a frame inside the lag of the keeper's own put-back is of before it; the keeper's numbers
        // are exact there, so the take-back still lands on the frame before in one step.
        var session = LaggingSession()
        var app = appOfAComeBack()
        let correction = correctionOfTheLog()
        let applied = try XCTUnwrap(app.keeper.applying(correction, markerReads: app.reading(session, at: 43.882)))
        app.move(&session, by: applied.change, keeper: applied.keeper, at: 43.882)
        run(&app, &session, from: 43.882, to: 48.808)
        session.pullsTheFrameBackOntoItsMap()
        run(&app, &session, from: 48.808, to: 48.95)
        XCTAssertEqual(app.putBacks, 1)
        let moment = try XCTUnwrap(app.originMovedAtFrameTime) + 0.05
        XCTAssertNil(app.reading(session, at: moment))
        let takeBack = try XCTUnwrap(app.keeper.takeBack(correction, markerReads: app.reading(session, at: moment)))
        app.move(&session, by: takeBack.change, keeper: takeBack.keeper, at: moment)
        run(&app, &session, from: moment, to: moment + 2)
        XCTAssertEqual(app.putBacks, 1)
        XCTAssertLessThan(largestDifference(session, matrix_identity_float4x4), 0.0005)
    }

    // MARK: - The app's choices, in the package

    func testATakeBackTheKeeperDoesNotHoldGoesByItsInverse() throws {
        let correction = correctionOfTheLog()
        let takeBack = try XCTUnwrap(FrameMarkerKeeper().takeBack(correction, markerReads: nil))
        XCTAssertTrue(takeBack.byItsInverse)
        XCTAssertEqual(takeBack.change, WorldOriginChange.takingBack(correction))
        XCTAssertEqual(takeBack.keeper, FrameMarkerKeeper())
        // Another correction than the one in force is not taken back from the marker either.
        var other = correction
        other.yawDegrees = 2
        let held = try XCTUnwrap(FrameMarkerKeeper().applying(other, markerReads: nil)).keeper
        XCTAssertTrue(try XCTUnwrap(held.takeBack(correction, markerReads: nil)).byItsInverse)
        XCTAssertFalse(try XCTUnwrap(held.takeBack(other, markerReads: nil)).byItsInverse)
    }

    func testThePutBackLineSaysWhetherARKitWentBackToItsMap() throws {
        let correction = correctionOfTheLog()
        XCTAssertNil(FrameMarkerKeeper().putBackRecordLine(markerReads: matrix_identity_float4x4), "no line without a correction")
        let keeper = try XCTUnwrap(FrameMarkerKeeper().applying(correction, markerReads: matrix_identity_float4x4)).keeper
        let back = try XCTUnwrap(keeper.putBackRecordLine(markerReads: matrix_identity_float4x4))
        XCTAssertTrue(back.contains("so ARKit dropped the corrected origin"), back)
        let drift = try XCTUnwrap(keeper.putBackRecordLine(markerReads: correction.transform * turn(0.7, shift: SIMD3(0.035, 0, 0))))
        XCTAssertTrue(drift.contains("so the map moved"), drift)
        XCTAssertFalse(drift.contains("dropped"), drift)
        for line in [back, drift] {
            XCTAssertFalse(line.contains("\u{2014}"), "no em dash")
        }
    }
}
