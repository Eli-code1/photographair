import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 119, the independent visuals audit (audit-placement-visuals.md): the sensor stands on the green, not in it
/// (M2); fades and glides instead of pops (S3, S4, S6, S8); a steadier floor for the strip (S2); the big arrow counts
/// the panel as covering the strip (S10); a way that loops near itself doesn't make the strip jump (m10); a calm
/// "Placed" line (m4) and a plainer line for a spot on the floor (m5). Made-up places, none of the owner's.
final class GuideAuditFixesTests: XCTestCase {

    // MARK: - M2: the sensor stands on the green

    /// Task 122 (the owner, build 101: "the box is too high above the countertop"): it stands on the real top under the
    /// green, drawn after the green in the table's fixed order, not on the green 2.5 cm up.
    func testTheSensorStandsOnTheRealTopUnderTheDrawnGreen() throws {
        let onGreen = SensorGhost.standLiftMeters(onDrawnGreen: true)
        XCTAssertGreaterThan(onGreen, 0, "never inside the top")
        XCTAssertLessThanOrEqual(onGreen, 0.005, "on it, not floating")
        let elsewhere = SensorGhost.standLiftMeters(onDrawnGreen: false)
        XCTAssertGreaterThan(elsewhere, 0)
        XCTAssertLessThan(elsewhere, 0.005, "on the real surface off the green")
    }

    func testWhereTheGreenIsDrawnIsKnownForThePlacement() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
        let patch = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        let point = try XCTUnwrap(patch.points.first)
        XCTAssertTrue(SensorGhost.isOnDrawnGreen(point, in: spots))
        XCTAssertFalse(SensorGhost.isOnDrawnGreen(point + SIMD3(0, 0, 2), in: spots), "off the table")
    }

    // MARK: - Fades and glides

    func testFadesTakeAThirdOfASecondAndAFifthWithReduceMotion() {
        XCTAssertEqual(GuideEase.fade(0, toward: 1, elapsed: 0.1, reduceMotion: false), Float(0.1 / GuideEase.fadeSeconds), accuracy: 1e-4)
        XCTAssertEqual(GuideEase.fade(0, toward: 1, elapsed: 0.1, reduceMotion: true), 0.5, accuracy: 1e-4)
        XCTAssertEqual(GuideEase.fade(1, toward: 0, elapsed: 1, reduceMotion: false), 0, "ends at the target")
        XCTAssertEqual(GuideEase.fade(0.4, toward: 0.4, elapsed: 0.1, reduceMotion: false), 0.4)
        XCTAssertEqual(GuideEase.fade(0, toward: 1, elapsed: 0, reduceMotion: false), 0, "a frame of no time moves nothing")
    }

    func testAHeightGlidesTowardItsNewValue() {
        let first = GuideEase.toward(0, 0.03, elapsed: 1.0 / 60, seconds: GuideEase.heightSeconds)
        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 0.005, "a 3 cm change isn't a jump in one frame")
        var y: Float = 0
        for _ in 0..<60 { y = GuideEase.toward(y, 0.03, elapsed: 1.0 / 60, seconds: GuideEase.heightSeconds) }
        XCTAssertEqual(y, 0.03, accuracy: 0.002, "there within a second")
    }

    func testTheSensorGlidesTurnsSmoothlyIgnoresJitterAndFadesInAfterAJump() throws {
        var motion = SensorGhostMotion()
        motion.update(target: SIMD3(1, 0.75, 1), targetAngle: 0, elapsed: 1.0 / 60, reduceMotion: false)
        XCTAssertEqual(try XCTUnwrap(motion.position), SIMD3(1, 0.75, 1), "the first place at once")
        // A 2 mm wobble of a still aim: nothing moves.
        motion.update(target: SIMD3(1.002, 0.75, 1), targetAngle: 0, elapsed: 1.0 / 60, reduceMotion: false)
        XCTAssertEqual(try XCTUnwrap(motion.position).x, 1, accuracy: 1e-6)
        // A sweep of 5 cm: part of the way in a frame, nearly there in a fifth of a second.
        motion.update(target: SIMD3(1.05, 0.75, 1), targetAngle: .pi / 2, elapsed: 1.0 / 60, reduceMotion: false)
        let x = try XCTUnwrap(motion.position).x
        XCTAssertGreaterThan(x, 1.0)
        XCTAssertLessThan(x, 1.04, "glides, doesn't step")
        XCTAssertGreaterThan(motion.angle, 0)
        XCTAssertLessThan(motion.angle, .pi / 4, "turns, doesn't snap a quarter turn")
        for _ in 0..<12 { motion.update(target: SIMD3(1.05, 0.75, 1), targetAngle: .pi / 2, elapsed: 1.0 / 60, reduceMotion: false) }
        XCTAssertEqual(try XCTUnwrap(motion.position).x, 1.05, accuracy: 0.003)
        for _ in 0..<30 { motion.update(target: SIMD3(1.05, 0.75, 1), targetAngle: .pi / 2, elapsed: 1.0 / 60, reduceMotion: false) }
        XCTAssertEqual(motion.angle, .pi / 2, accuracy: 0.02)
        // A jump from the aim to the spot 60 cm away: drawn there, faded in.
        motion.update(target: SIMD3(1.65, 0.75, 1), targetAngle: .pi / 2, elapsed: 1.0 / 60, reduceMotion: false)
        XCTAssertEqual(try XCTUnwrap(motion.position).x, 1.65, accuracy: 1e-5, "no slide across the table")
        XCTAssertLessThan(motion.opacity, 0.2, "fades in")
        for _ in 0..<20 { motion.update(target: SIMD3(1.65, 0.75, 1), targetAngle: .pi / 2, elapsed: 1.0 / 60, reduceMotion: false) }
        XCTAssertEqual(motion.opacity, 1, accuracy: 1e-4)
        // The short way round: from just under a half turn to just over minus a half turn is a small turn.
        var round = SensorGhostMotion()
        round.update(target: .zero, targetAngle: 3.0, elapsed: 0, reduceMotion: false)
        round.update(target: .zero, targetAngle: -3.0, elapsed: 1.0 / 60, reduceMotion: false)
        XCTAssertGreaterThan(abs(round.angle), 2.9, "never the long way round through facing away")
    }

    // MARK: - S2: a steadier floor

    func testTheStripsFloorIsTheMiddleOfReadingsThatAgreeWithTheScan() throws {
        var readings = GuideFloorReadings()
        XCTAssertEqual(readings.add(0.004, modelFloorY: 0, scan: nil), 0.004)
        XCTAssertEqual(try XCTUnwrap(readings.add(0.006, modelFloorY: 0, scan: nil)), 0.005, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(readings.add(0.035, modelFloorY: 0, scan: nil)), 0.005, accuracy: 1e-5, "a rug 3.5 cm up: left out")
        XCTAssertEqual(try XCTUnwrap(readings.add(0.019, modelFloorY: 0, scan: nil)), 0.006, accuracy: 1e-5, "one high reading moves the middle little")
        for value: Float in [0.01, 0.012, 0.011, 0.013, 0.01] { _ = readings.add(value, modelFloorY: 0, scan: nil) }
        XCTAssertEqual(try XCTUnwrap(readings.add(0.011, modelFloorY: 0, scan: nil)), 0.011, accuracy: 1e-5, "only the last few count")
        var none = GuideFloorReadings()
        XCTAssertNil(none.add(0.05, modelFloorY: 0, scan: nil), "nothing agrees yet")
    }

    func testTheStripLiesThreeCentimetresOverTheFloor() {
        XCTAssertGreaterThanOrEqual(GuideRibbon.liftMeters, 0.03, "over a live floor reading's noise while real things hide what's behind them")
        XCTAssertLessThan(GuideRibbon.liftMeters, 0.05)
    }

    // MARK: - S10: the panel covers the strip

    func testTheBigArrowCountsTheStripUnderThePanelAsOutOfView() throws {
        let size = SIMD2<Float>(1194, 834)
        let camera = ViewCamera.looking(from: SIMD3(0, 1.3, 0), at: SIMD3(0, 1.0, -2), verticalFOVRadians: 0.9, viewportSize: size)
        // A short strip on the floor ahead, low on the screen.
        let strip: [SIMD3<Float>] = [SIMD3(0, 0.02, -2.4), SIMD3(0, 0.02, -2.9)]
        let lowest = try strip.map { try XCTUnwrap(camera.project($0)).y }.min() ?? 0
        let spotBehind = SIMD3<Float>(0, 0.75, 3)
        XCTAssertNil(CO2GuideTurnCue.cue(camera: camera, strip: strip, spot: spotBehind, isClose: false), "the strip is on the screen")
        let cue = CO2GuideTurnCue.cue(camera: camera, strip: strip, spot: spotBehind, isClose: false,
                                      coveredBottomPoints: size.y - lowest + 20)
        XCTAssertEqual(cue?.kind, .toTheArrows, "under the hint card no chevron shows, so the big arrow does")
    }

    // MARK: - m10: a way that loops near itself

    func testThePersonsPlaceStaysOnThePartOfTheWayTheyAreOn() {
        // Out along z = 0, round, and back along z = 0.3 (a way round the end of a table).
        let way = SensorSpotWay(points: [SIMD3(0, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 0, 0.3), SIMD3(0, 0, 0.3)], chevrons: [])
        let person = SIMD3<Float>(1.0, 1.3, 0.16)
        let anywhere = way.progress(of: person).meters
        XCTAssertGreaterThan(anywhere, 3, "the nearest point anywhere lies on the way back (the bug)")
        let near = way.progress(of: person, near: 0.9).meters
        XCTAssertEqual(near, 1.0, accuracy: 0.01, "near where they were: on the way out")
        // Off that part by far more than the leave distance: anywhere.
        let far = way.progress(of: SIMD3(1.0, 1.3, 2.0), near: 0.9)
        XCTAssertGreaterThan(far.meters, 3)
    }

    // MARK: - m4 and m5: the panel's lines

    func testThePanelSaysPlacedAndAPlainLineForASpotOnTheFloor() {
        let target = MonitorPlacementTarget(position: SIMD3(0, 0.75, -2), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                            roomMeters: 0.2, areaSquareMeters: 0.3, isBest: true)
        XCTAssertEqual(CO2GuidePhase.message(for: .onGreen, target: target, greenIsShown: true, isPlaced: true), .co2GuidePlaced)
        XCTAssertEqual(AppMessage.co2GuidePlaced.kind, .information)
        XCTAssertEqual(AppMessage.co2GuidePlaced.texts, ["Placed"])
        XCTAssertEqual(CO2GuidePhase.message(for: .onGreen, target: target, greenIsShown: true), .co2GuideSetOnGreen)
        XCTAssertEqual(CO2GuideText.noTopHere, "Set it on a table or shelf near here")
    }
}
