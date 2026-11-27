import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 116 (the owner, build 99: "if you're not looking for the arrows or the spot, it is a little confusing ...
/// something bigger that really clues someone in, like this is, you need to look this way"). When neither the floor
/// arrows nor the spot are on the screen, one big arrow at the screen's edge says which way to turn, with one calm
/// line under it. It goes as soon as the arrows or the spot come into view. Made-up places, none of the owner's.
final class CO2GuideTurnCueTests: XCTestCase {
    private let size = SIMD2<Float>(1194, 834)

    /// Standing at the origin with the iPad at chest height, looking level along -z (or wherever `at` says).
    private func camera(at target: SIMD3<Float>) -> ViewCamera {
        ViewCamera.looking(from: SIMD3(0, 1.3, 0), at: target, verticalFOVRadians: 0.9, viewportSize: size)
    }

    /// The drawn strip: on the floor from 0.4 m behind the person on to 3 m behind.
    private let stripBehind: [SIMD3<Float>] = [SIMD3(0, 0.02, 0.4), SIMD3(0, 0.02, 3)]
    private let spotBehind = SIMD3<Float>(0, 0.75, 3.4)

    func testTurnedAwayFromTheArrowsTheBigArrowPointsBackToThem() throws {
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: stripBehind, spot: spotBehind, isClose: false))
        XCTAssertEqual(cue.kind, .toTheArrows)
        XCTAssertEqual(cue.pointer.side, .behind)
        XCTAssertEqual(CO2GuideTurnCue.line(for: cue.kind), CO2GuideText.arrowsThisWay)
    }

    func testFacingTheArrowsThereIsNoBigArrow() {
        XCTAssertNil(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 0, 2)), strip: stripBehind, spot: spotBehind, isClose: false))
    }

    func testWithTheSpotOnTheScreenThereIsNoBigArrowEvenWithTheArrowsOutOfView() {
        // The arrows lie behind, the spot is ahead on the screen.
        XCTAssertNil(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: stripBehind, spot: SIMD3(0.2, 0.75, -2.5), isClose: false))
    }

    func testTurnedAwayFromTheSpotWithNoArrowsTheBigArrowPointsToTheSpot() throws {
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: [], spot: SIMD3(2.5, 0.75, 0), isClose: false))
        XCTAssertEqual(cue.kind, .toTheSpot)
        XCTAssertEqual(cue.pointer.side, .right)
        XCTAssertGreaterThan(cue.pointer.position.x, size.x / 2, "on the right edge")
        XCTAssertEqual(CO2GuideTurnCue.line(for: cue.kind), CO2GuideText.spotThisWay)
    }

    func testUpCloseTheBigArrowPointsToTheSpotNotTheLastChevrons() throws {
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: stripBehind, spot: spotBehind, isClose: true))
        XCTAssertEqual(cue.kind, .toTheSpot)
    }

    func testNoSpotNoBigArrow() {
        XCTAssertNil(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: stripBehind, spot: nil, isClose: false))
    }

    func testTheBigArrowIsClearlyBiggerThanTheEdgeArrowAndStaysClearOfThePanel() throws {
        XCTAssertGreaterThanOrEqual(CO2GuideTurnCue.diameterPoints, 2 * CO2GuideConstants.arrowDiameterPoints)
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: stripBehind, spot: spotBehind, isClose: false))
        XCTAssertLessThanOrEqual(cue.pointer.position.y, size.y - CO2GuideConstants.panelClearancePoints, "above the panel")
    }

    // MARK: - When it shows

    func testItWaitsAMomentBeforeShowingAndGoesAfterItsHold() throws {
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.0, -2)), strip: stripBehind, spot: spotBehind, isClose: false))
        var timing = CO2GuideTurnCueTiming()
        XCTAssertNil(timing.update(cue, now: 0), "a sweep of the iPad past the arrows shows nothing")
        XCTAssertNil(timing.update(cue, now: CO2GuideTurnCue.appearAfterSeconds / 2))
        XCTAssertEqual(timing.update(cue, now: CO2GuideTurnCue.appearAfterSeconds + 0.01), cue)
        // Task 119: it stays a moment (`holdSeconds`) so it never flicks on and off at the arrows' edge, then goes.
        XCTAssertEqual(timing.update(nil, now: CO2GuideTurnCue.appearAfterSeconds + 0.05), cue, "held")
        let gone = CO2GuideTurnCue.appearAfterSeconds + 0.01 + CO2GuideTurnCue.holdSeconds
        XCTAssertNil(timing.update(nil, now: gone), "the arrows came into view: gone after the hold")
        XCTAssertNil(timing.update(cue, now: gone + 0.1), "and it waits again")
        // While shown, a turn of the iPad moves it at once.
        _ = timing.update(cue, now: 10)
        XCTAssertNotNil(timing.update(cue, now: 11))
        var moved = cue
        moved.pointer.position.x += 40
        XCTAssertEqual(timing.update(moved, now: 11.05), moved)
    }

    func testItsLinesAreCalmInformation() {
        let message = AppMessage.co2GuideTurnCue
        XCTAssertEqual(message.kind, .information)
        // Review S6: and the big arrow's VoiceOver labels for the arrows.
        XCTAssertEqual(Set(message.texts), Set([CO2GuideText.arrowsThisWay, CO2GuideText.spotThisWay] + CO2GuideText.arrowsDirectionTexts))
        for text in message.texts {
            XCTAssertFalse(text.contains("\u{2014}"))
            XCTAssertFalse(text.contains("!"))
        }
    }
}
