import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 119's review (task-119-review.md): the sensor at the aim stands on the green's own height whatever the aim's
/// reading (M1); the strip's end has a little hysteresis and the recorder doesn't repeat a flip (S3); the faint copy's
/// own space starts at the person's real place on a looping way (m2); the start glides back too (m1); the big arrow
/// follows a turn during its hold (m5); VoiceOver hears "Good spot" each time the green is reached again (m6). Made-up
/// places, none of the owner's.
final class GuideArrowsReviewTests: XCTestCase {

    // MARK: - M1: the sensor on the green's own height

    func testTheSensorAtTheAimStandsOnTheGreensOwnHeightWhateverTheReading() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
        let patch = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        let rectangle = try XCTUnwrap(patch.rectangles.first)
        let level = rectangle.transform.position.y
        let point = SIMD3<Float>(rectangle.transform.position.x, level, rectangle.transform.position.z)
        // Task 122: on the real top, not on the drawn green 2.5 cm over it.
        let wanted = level + SensorGhost.standLiftMeters(onDrawnGreen: true)
        for offset: Float in [-0.01, 0, 0.01] {
            let hit = point + SIMD3(0.01, offset, -0.01)
            let standing = SensorGhost.standingPoint(hit, spots: spots)
            XCTAssertEqual(standing.y, wanted, accuracy: 1e-4, "a reading \(offset * 100) cm off the green: on the green, not in it or over it")
            XCTAssertEqual(standing.x, hit.x, accuracy: 1e-6, "where the aim is, seen from above")
            XCTAssertEqual(standing.z, hit.z, accuracy: 1e-6)
        }
        // Off the green: on the surface the aim met.
        let off = point + SIMD3(0, -0.01, 2)
        XCTAssertEqual(SensorGhost.standingPoint(off, spots: spots).y, off.y + SensorGhost.standLiftMeters(onDrawnGreen: false), accuracy: 1e-6)
    }

    // MARK: - S3: hysteresis at the strip's end, a calm recorder

    func testTheStripShowsAgainOnlyALittleBeforeTheLineItHidAt() {
        func state(_ progress: Float, last: GuideStrip?) -> GuideStrip {
            GuideStrip.state(routeMeters: 2, progressMeters: progress, ownSpaceEndMeters: 2, stage: .close, hasSpot: true, isPlaced: false, last: last)
        }
        let shown = state(1.8, last: nil)
        XCTAssertNil(shown.hiddenBecause)
        let hidden = state(1.86, last: shown)
        XCTAssertEqual(hidden.hiddenBecause, .reachedTheEnd, "less than a whole chevron left")
        XCTAssertEqual(state(1.84, last: hidden).hiddenBecause, .reachedTheEnd, "a centimetre or two back: still hidden")
        XCTAssertEqual(state(1.76, last: hidden).hiddenBecause, .reachedTheEnd)
        XCTAssertNil(state(1.74, last: hidden).hiddenBecause, "10 cm back: shown again")
    }

    func testTheRecorderWritesAFlipBackAtMostOnceASecond() {
        var log = GuideStripLog()
        let shown = GuideStrip.state(routeMeters: 2, progressMeters: 1.8, ownSpaceEndMeters: 2, stage: .close, hasSpot: true, isPlaced: false)
        var end = shown
        end.hiddenBecause = .reachedTheEnd
        XCTAssertNotNil(log.line(for: shown, now: 0))
        XCTAssertNotNil(log.line(for: end, now: 0.5), "hidden: at once")
        XCTAssertNil(log.line(for: shown, now: 0.6), "back to what it just left: not within a second")
        XCTAssertNil(log.line(for: end, now: 0.7))
        XCTAssertNotNil(log.line(for: shown, now: 1.6), "a second on, the change is written")
        var placed = shown
        placed.hiddenBecause = .placed
        XCTAssertNotNil(log.line(for: placed, now: 1.65), "placed: always at once")
    }

    // MARK: - m2: the faint copy's own space on a looping way

    func testTheOwnSpaceStartsAtThePersonsRealPlaceOnALoopingWay() throws {
        let date = Date(timeIntervalSince1970: 0)
        func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) throws -> RoomSurface {
            let middle = (a + b) / 2
            let along = b - a
            return RoomSurface(kind: .wall, transform: try SpatialTransform(translation: SIMD3(middle.x, 1.25, middle.y)).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                               dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
        }
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 5), SIMD2(0, 5)]
        // A short wall standing out from the near wall at x = 3, across the way out but not the way back.
        let walls = try corners.indices.map { try wall(corners[$0], corners[($0 + 1) % 4]) } + [try wall(SIMD2(3, 0), SIMD2(3, 0.7))]
        var floorMatrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        floorMatrix.columns.3 = SIMD4(3, 0, 2.5, 1)
        let floor = RoomSurface(kind: .floor, transform: try SpatialTransform(validating: floorMatrix), dimensions: CodableVector3(x: 6, y: 5, z: 0))
        let geometry = RoomGeometry(source: .fixture, surfaces: walls + [floor], objects: [], capturedAt: date)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(5, 0.75, 4)))
        // Out along z = 0.5 past the short wall, round, and back along z = 1.0.
        let points: [SIMD3<Float>] = [SIMD3(0.5, 0, 0.5), SIMD3(5, 0, 0.5), SIMD3(5, 0, 1.0), SIMD3(0.5, 0, 1.0)]
        let person = SIMD3<Float>(1.0, 1.3, 0.76)
        let anywhere = guide.ownSpaceMeters(along: points, from: person)
        XCTAssertGreaterThan(anywhere, 8, "measured from the way back, past the short wall (the bug)")
        let near = guide.ownSpaceMeters(along: points, from: person, progressMeters: 0.5)
        XCTAssertLessThan(near, 3, "from the person's real place on the way out, the faint copy stops at the short wall")
    }

    // MARK: - m1: the start glides back too

    func testTheStartGlidesBackSoChevronsNearTheFeetFadeIn() {
        XCTAssertEqual(GuideChevronTrail.followedStart(shown: 1.0, target: 0.5, elapsed: 1.0 / 60), 1.0 - 2.0 / 60, accuracy: 1e-4,
                       "turning round: back at the same glide, not at once")
        XCTAssertEqual(GuideChevronTrail.followedStart(shown: 1.0, target: 0.99, elapsed: 1.0 / 60), 0.99, accuracy: 1e-5)
    }

    // MARK: - m5: the big arrow follows a turn during its hold

    func testDuringItsHoldTheBigArrowKeepsItsKindButFollowsTheTurn() {
        func cue(_ kind: CO2GuideTurnCue.Kind, x: Float) -> CO2GuideTurnCue.Cue {
            CO2GuideTurnCue.Cue(kind: kind, pointer: EdgePointer.Pointer(position: SIMD2(x, 400), angle: .pi, side: .left))
        }
        var timing = CO2GuideTurnCueTiming()
        _ = timing.update(cue(.toTheArrows, x: 100), now: 0)
        XCTAssertEqual(timing.update(cue(.toTheArrows, x: 100), now: 0.7)?.kind, .toTheArrows)
        // Second review m1: worked out for the held kind on this look, so it follows the turn toward its own target.
        let held = timing.update(cue(.toTheSpot, x: 300), now: 0.8, heldKind: { cue($0, x: 120) })
        XCTAssertEqual(held?.kind, .toTheArrows, "the kind holds")
        XCTAssertEqual(held?.pointer.position.x, 120, "and it points where the iPad now turns toward the arrows")
    }

    // MARK: - m6: "Good spot" each time the green is reached again

    func testVoiceOverHearsGoodSpotEachTimeTheGreenIsReachedAgain() {
        var line = GuideGoodSpotLine()
        XCTAssertTrue(line.update(onGreen: true, now: 0))
        XCTAssertFalse(line.update(onGreen: true, now: 0.5), "still on it")
        XCTAssertFalse(line.update(onGreen: false, now: 1))
        XCTAssertFalse(line.update(onGreen: true, now: 1.5), "back within a few seconds: not again (the phase flips about once a second)")
        XCTAssertFalse(line.update(onGreen: false, now: 2))
        XCTAssertTrue(line.update(onGreen: true, now: 4), "reached again later: said again")
    }
}
