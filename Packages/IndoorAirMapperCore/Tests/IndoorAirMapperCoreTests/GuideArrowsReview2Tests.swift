import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 119's second review (task-119-review2.md): the last step is drawn over real things only where the person can
/// see it (M1); a book on the green keeps its own height (S1); the faint copy's end goes back at once (S2); a hiding
/// strip fades from the strength last shown (S4); the big arrow keeps one kind for words and direction during its hold
/// and goes at once when its target comes into view (m1). Made-up places, none of the owner's.
final class GuideArrowsReview2Tests: XCTestCase {

    // MARK: - M1: the last step over real things only where the person sees it

    func testTheLastStepIsDrawnOverRealThingsOnlyInTheOwnSpaceAndNearWhereToStand() {
        let strip = GuideStrip.state(routeMeters: 3, progressMeters: 1.5, ownSpaceEndMeters: 3, stage: .close, hasSpot: true, isPlaced: false)
        XCTAssertTrue(GuideStrip.drawsTheStepOverRealThings(strip, personToStandMeters: 1.2))
        XCTAssertFalse(GuideStrip.drawsTheStepOverRealThings(strip, personToStandMeters: 3), "from the hallway or the far side of the room")
        XCTAssertFalse(GuideStrip.drawsTheStepOverRealThings(strip, personToStandMeters: nil))
        var walled = strip
        walled.faintEndMeters = 2.2
        XCTAssertFalse(GuideStrip.drawsTheStepOverRealThings(walled, personToStandMeters: 1.2), "a wall or doorway between: real things hide it")
        var hidden = strip
        hidden.hiddenBecause = .reachedTheEnd
        XCTAssertFalse(GuideStrip.drawsTheStepOverRealThings(hidden, personToStandMeters: 0.2))
    }

    // MARK: - S1: a book on the green keeps its height

    func testABookOnTheGreenKeepsItsOwnHeightAsPlaceHereDoes() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
        let rectangle = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }?.rectangles.first)
        let level = rectangle.transform.position.y
        let point = SIMD3<Float>(rectangle.transform.position.x, level, rectangle.transform.position.z)
        // Task 122: on the real top under the green.
        let onTheGreen = level + SensorGhost.standLiftMeters(onDrawnGreen: true)
        XCTAssertEqual(SensorGhost.standingPoint(point + SIMD3(0, 0.05, 0), spots: spots).y, level + 0.05 + 0.002, accuracy: 1e-4,
                       "a book 5 cm high: on the book")
        XCTAssertEqual(SensorGhost.standingPoint(point + SIMD3(0, 0.02, 0), spots: spots).y, onTheGreen, accuracy: 1e-4, "a reading 2 cm high: the green")
        XCTAssertEqual(SensorGhost.standingPoint(point - SIMD3(0, 0.05, 0), spots: spots).y, onTheGreen, accuracy: 1e-4, "under it: the green")
    }

    // MARK: - S2: the faint end goes back at once

    func testTheFaintCopysEndGlidesForwardAndGoesBackAtOnce() {
        XCTAssertEqual(GuideChevronTrail.followedFaintEnd(shown: 2.0, target: 0.8, elapsed: 1.0 / 60), 0.8, accuracy: 1e-5, "a wall came between")
        XCTAssertEqual(GuideChevronTrail.followedFaintEnd(shown: 0.8, target: 2.0, elapsed: 1.0 / 60), 0.8 + 2.0 / 60, accuracy: 1e-4)
        XCTAssertEqual(GuideChevronTrail.followedFaintEnd(shown: nil, target: 1.5, elapsed: 1), 1.5)
    }

    // MARK: - S4: a hiding strip fades

    func testAHidingStripFadesFromTheStrengthLastShown() {
        let shown = GuideStrip.state(routeMeters: 2, progressMeters: 0.5, ownSpaceEndMeters: 2, stage: .far, hasSpot: true, isPlaced: false)
        let drawn = GuideStrip.drawnStrength(shown, lastShown: nil)
        XCTAssertEqual(drawn.opacity, GuideStrip.opacity)
        XCTAssertEqual(drawn.faint, GuideStrip.faintOpacity)
        let placed = GuideStrip.state(routeMeters: 2, progressMeters: 0.5, ownSpaceEndMeters: 2, stage: .far, hasSpot: true, isPlaced: true)
        let fading = GuideStrip.drawnStrength(placed, lastShown: (GuideStrip.opacity, GuideStrip.faintOpacity))
        XCTAssertEqual(fading.opacity, GuideStrip.opacity, "never blinks out: the fade runs from what was shown")
        XCTAssertEqual(fading.faint, GuideStrip.faintOpacity)
    }

    // MARK: - m1: one kind for words and direction, gone at once when in view

    private func cue(_ kind: CO2GuideTurnCue.Kind, x: Float) -> CO2GuideTurnCue.Cue {
        CO2GuideTurnCue.Cue(kind: kind, pointer: EdgePointer.Pointer(position: SIMD2(x, 400), angle: .pi, side: .left))
    }

    func testDuringItsHoldTheBigArrowPointsWhereItsOwnWordsSay() {
        var timing = CO2GuideTurnCueTiming()
        _ = timing.update(cue(.toTheArrows, x: 100), now: 0)
        _ = timing.update(cue(.toTheArrows, x: 100), now: 0.7)
        // The spot's cue now, within the hold: the arrows' cue for the same look, worked out for the held kind.
        let held = timing.update(cue(.toTheSpot, x: 300), now: 0.8, heldKind: { $0 == .toTheArrows ? self.cue(.toTheArrows, x: 140) : nil })
        XCTAssertEqual(held?.kind, .toTheArrows)
        XCTAssertEqual(held?.pointer.position.x, 140, "toward the arrows, as its words say, not toward the spot")
        // The held kind's target came into view: gone at once.
        XCTAssertNil(timing.update(cue(.toTheSpot, x: 300), now: 0.85, heldKind: { _ in nil }))
    }

    func testTurningTowardTheArrowsEndsTheBigArrowAtOnce() {
        var timing = CO2GuideTurnCueTiming()
        _ = timing.update(cue(.toTheArrows, x: 100), now: 0)
        XCTAssertNotNil(timing.update(cue(.toTheArrows, x: 100), now: 0.7))
        XCTAssertNil(timing.update(nil, now: 0.75), "the arrows are in view: no arrow pointing the old way")
        XCTAssertNil(timing.update(cue(.toTheArrows, x: 100), now: 1.4), "and not back within the usual wait")
    }

    func testTheCueCanBeWorkedOutForAGivenKind() {
        let size = SIMD2<Float>(1194, 834)
        let camera = ViewCamera.looking(from: SIMD3(0, 1.3, 0), at: SIMD3(0, 1.0, -2), verticalFOVRadians: 0.9, viewportSize: size)
        let strip: [SIMD3<Float>] = [SIMD3(0, 0.02, 0.4), SIMD3(0, 0.02, 3)]
        let spot = SIMD3<Float>(3, 0.75, 0)
        XCTAssertEqual(CO2GuideTurnCue.cue(camera: camera, strip: strip, spot: spot, isClose: false)?.kind, .toTheArrows)
        let forSpot = CO2GuideTurnCue.cue(camera: camera, strip: strip, spot: spot, isClose: false, kind: .toTheSpot)
        XCTAssertEqual(forSpot?.kind, .toTheSpot)
        XCTAssertEqual(forSpot?.pointer.side, .right, "toward the spot on the right")
        XCTAssertNil(CO2GuideTurnCue.cue(camera: camera, strip: [], spot: spot, isClose: false, kind: .toTheArrows), "no arrows: no arrows cue")
    }
}
