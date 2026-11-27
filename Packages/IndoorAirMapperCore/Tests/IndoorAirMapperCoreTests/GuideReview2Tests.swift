import XCTest
import simd
@testable import IndoorAirMapperCore

/// The second review of task 116 (task-116-review2.md): a strip behind a wall isn't in view (S1), a spot with no room
/// for the sensor is given up (S2), the big arrow holds still at the 30 degree edge of "behind" (S3), the ring keeps
/// clear of the sensor (m1), and the strip's start and a moved spot are decided in the package where tests reach them
/// (m3). Made-up rooms and tops, none of the owner's.
final class GuideReview2Tests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let size = SIMD2<Float>(1194, 834)

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                           dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
    }

    private func camera(from eye: SIMD3<Float> = SIMD3(0, 1.3, 0), at target: SIMD3<Float>) -> ViewCamera {
        ViewCamera.looking(from: eye, at: target, verticalFOVRadians: 0.9, viewportSize: size)
    }

    // MARK: - S1: a strip behind a wall is not in view

    func testAStripOnTheScreenBehindAWallStillGetsTheBigArrow() throws {
        // A hall along x; the person at the origin faces -z, where a wall at z = -1 hides the room behind it. The way
        // starts behind them, runs along the hall to a door off to the right and on into the room behind the wall.
        let looking = camera(at: SIMD3(0, 1.0, -3))
        let strip: [SIMD3<Float>] = [SIMD3(0, 0.02, 0.6), SIMD3(3, 0.02, 0.6), SIMD3(3, 0.02, -2), SIMD3(0, 0.02, -2.5)]
        let spot = SIMD3<Float>(-0.5, 0.75, -2.5)
        let behindTheWall: (SIMD3<Float>) -> Bool = { $0.z > -1 }
        XCTAssertNil(CO2GuideTurnCue.cue(camera: looking, strip: strip, spot: spot, isClose: false, spotIsBehindAWall: true),
                     "projection alone: the strip in the room counts as in view")
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: strip, spot: spot, isClose: false, spotIsBehindAWall: true,
                                                    stripIsInSight: behindTheWall), "the wall hides that part of the strip")
        XCTAssertEqual(cue.kind, .toTheArrows)
    }

    func testThePlanSaysWhatIsInSight() throws {
        // A wall at z = -1 from x -3 to 3 with a door 0.9 m wide in its middle.
        let surfaces = [
            try wall(from: SIMD2(-3, -1), to: SIMD2(3, -1)),
            RoomSurface(kind: .door, transform: try transform(0, 1.0, -1), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0)),
            RoomSurface(kind: .floor, transform: try transform(0, 0, 0), dimensions: CodableVector3(x: 6, y: 6, z: 0)),
        ]
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: date)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(2, 0.75, -2.5)))
        let person = SIMD3<Float>(0, 1.3, 0.5)
        XCTAssertFalse(guide.isInSight(SIMD3(2, 0, -2), from: person), "behind the wall")
        XCTAssertTrue(guide.isInSight(SIMD3(0, 0, -2), from: person), "through the door")
        XCTAssertTrue(guide.isInSight(SIMD3(2, 0, 0.5), from: person), "on this side")
    }

    // MARK: - S2: a spot with no room for the sensor is given up

    func testAShelfWithNoRoomLeftIsGivenUpOnceThePointsOnTheScreenWereLookedAt() throws {
        let floorY = LiveTopsRoom.floorY
        // A long shelf whose scan box is 30 cm deep, its real top only the front 15 cm.
        let shelf = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.8, depth: 0.3, height: 0.85)
        let geometry = try LiveTopsRoom.room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let real = LiveTopsRoom.Surface(y: floorY + 0.85, x: 0.1...2.9, z: 1.35...1.5)
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        // Its far right end is never on the screen.
        LiveTopsRoom.look(&live, from: SIMD3(1.2, floorY + 1.5, 0.7), at: [real], start: 0, seconds: 20, inView: { $0.x < 2.3 })
        let shown = live.shown(spots)
        XCTAssertNil(MonitorPlacementTarget.footing(of: target, in: shown), "no room left for the sensor")
        XCTAssertTrue(live.refuses(target, shown: shown), "given up, not waiting for the far end")
    }

    func testASpotWithNoRoomIsGivenUpAfterFourSecondsInView() {
        var wait = GuideNoRoomWait()
        XCTAssertFalse(wait.update(noRoom: true, topInView: true, now: 0))
        XCTAssertFalse(wait.update(noRoom: true, topInView: false, now: 3), "time with the top off the screen doesn't count")
        XCTAssertFalse(wait.update(noRoom: true, topInView: true, now: 5))
        XCTAssertFalse(wait.update(noRoom: true, topInView: true, now: 7.9))
        XCTAssertTrue(wait.update(noRoom: true, topInView: true, now: 9.1), "4 s in view: given up")
        XCTAssertFalse(wait.update(noRoom: false, topInView: true, now: 10), "room again: the wait starts over")
        XCTAssertFalse(wait.update(noRoom: true, topInView: true, now: 11))
    }

    // MARK: - S3: the big arrow holds still at the edge of "behind"

    func testTheBigArrowHoldsItsPlaceAcrossThirtyDegreesFromStraightBehind() throws {
        func target(degreesFromBehind: Float) -> SIMD3<Float> {
            let angle = degreesFromBehind * .pi / 180
            return SIMD3(3 * sin(angle), 1.3, 3 * cos(angle))
        }
        let level = camera(at: SIMD3(0, 1.3, -2))
        let inside = try XCTUnwrap(CO2GuideTurnCue.cue(camera: level, strip: [], spot: target(degreesFromBehind: 29), isClose: true))
        let outside = try XCTUnwrap(CO2GuideTurnCue.cue(camera: level, strip: [], spot: target(degreesFromBehind: 31), isClose: true,
                                                        lastBehindTurn: inside.behindTurn))
        XCTAssertEqual(inside.pointer.position.y, outside.pointer.position.y, accuracy: 1, "no hop up or down")
        XCTAssertEqual(inside.pointer.position.x, outside.pointer.position.x, accuracy: 1)
        XCTAssertEqual(inside.pointer.angle, outside.pointer.angle, accuracy: 0.05)
        XCTAssertEqual(CO2GuideTurnCue.lineIsBelow(pointerY: inside.pointer.position.y, height: size.y),
                       CO2GuideTurnCue.lineIsBelow(pointerY: outside.pointer.position.y, height: size.y), "the line stays on its side")
    }

    // MARK: - m1: the ring keeps clear of the sensor

    func testTheRingNeverRunsThroughTheSensor() {
        let diameter = GuideRing.diameter(distanceMeters: 1.4)
        XCTAssertFalse(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: 0.16, ringDiameterMeters: diameter, isPlaced: false),
                       "the ring's line would pass through the sensor 16 cm away")
        let clear = diameter / 2 + CO2GuideConstants.sensorWidthMeters / 2 + 0.031
        XCTAssertTrue(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: clear, ringDiameterMeters: diameter, isPlaced: false))
        XCTAssertTrue(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: nil, ringDiameterMeters: diameter, isPlaced: false))
    }

    // MARK: - m3: the strip's start on the rounded way, a moved spot

    func testTheStripStartIsTakenOnTheRoundedWaySoItReachesTheEndAfterACorner() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 0, 2)]
        let rounded = SensorSpotWay(points: GuideRibbon.rounded(points), chevrons: [])
        let nearTheEnd = rounded.lookAhead(from: rounded.points[0], meters: rounded.lengthMeters - 0.05)
        let start = GuideRibbon.stripStartMeters(of: nearTheEnd, along: points)
        XCTAssertNotNil(GuideRibbon.drawing(along: points, fromMeters: start), "5 cm before the end after a corner, the strip is still there")
    }

    func testOnACounterWhoseGreenByTheSpotWasCutTheSpotMovesToWhereTheSensorFits() throws {
        let counter = RoomObject(category: "table", transform: try transform(0, 0.45, 0), dimensions: CodableVector3(x: 2.0, y: 0.9, z: 0.6))
        let spots = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: [], objects: [counter], capturedAt: date), vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        XCTAssertNil(MonitorPlacementTarget.followedSpot(of: target, in: spots), "room at the spot: it stays")
        // The live top drew nothing within 40 cm of the spot (seen through there).
        var patches = spots.patches
        let kept = MonitorPlacementPatch.Inset(transform: try transform(target.position.x + 0.7, 0.9, 0), halfSize: SIMD2(0.3, 0.25))
        patches[0] = patches[0].cut(at: kept)
        patches[0].points = patches[0].points.filter { point in patches[0].rectangles.contains { $0.contains(point) } }
        let shown = MonitorPlacementSpots(patches: patches, fallback: nil)
        let moved = try XCTUnwrap(MonitorPlacementTarget.followedSpot(of: target, in: shown), "the spot moves to where the sensor fits")
        XCTAssertGreaterThan(simd_distance(SIMD2(moved.x, moved.z), SIMD2(target.position.x, target.position.z)), MonitorPlacementTarget.footingMovesRouteMeters)
        XCTAssertNotNil(SensorGhost.drawnHeight(under: moved, alongX: target.alongX, in: patches[0]), "the whole sensor on drawn green there")
    }
}
