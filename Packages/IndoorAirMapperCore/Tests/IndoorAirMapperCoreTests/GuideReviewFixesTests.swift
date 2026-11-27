import XCTest
import simd
@testable import IndoorAirMapperCore

/// The review of task 116 (task-116-review.md): the green cut at the 5 cm line on any box size (M1), the big arrow
/// turning to a side for a target behind (S1), the spot moved to where the sensor fits taking the route with it (S3),
/// the read outline cutting only the side seen through and only once every point was looked at (S4), a spot behind a
/// wall not in view (S5), the big arrow's VoiceOver words (S6), the faint strip only in the person's own space (S7),
/// the ring only where no sensor stands (m1), and an old way given up once the person is far from it (m2). Made-up
/// rooms and boxes, none of the owner's.
final class GuideReviewFixesTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                           dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
    }

    // MARK: - M1: the green starts 5 cm in on any box

    /// Seen from above, how far `point` lies inside the box's footprint along x and along z.
    private func inside(_ point: SIMD3<Float>, of object: RoomObject) -> SIMD2<Float> {
        let local = object.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let half = simd_abs(object.dimensions.simd) / 2
        return SIMD2(half.x - abs(local.x), half.z - abs(local.z))
    }

    func testTheGreenStartsFiveCentimetresInOnBoxesOfAnySize() throws {
        let margin = MonitorPlacementSpots.edgeMarginMeters
        let depths: [Float] = [0.603, 0.21, 0.22, 0.23, 0.24, 0.25, 0.26, 0.27, 0.28, 0.29]
        for depth in depths {
            let top = RoomObject(category: "table", transform: try transform(0, 0.375, 0), dimensions: CodableVector3(x: 0.733, y: 0.75, z: depth))
            let spots = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: [], objects: [top], capturedAt: date), vents: [])
            let patch = try XCTUnwrap(spots.patches.first, "a \(depth) m deep top has green")
            var nearest = SIMD2<Float>(repeating: .infinity)
            for rectangle in patch.rectangles {
                let matrix = rectangle.transform.simdMatrix
                for (a, b) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(Float, Float)] {
                    let corner = matrix * SIMD4<Float>(a * rectangle.width / 2, 0, b * rectangle.depth / 2, 1)
                    nearest = simd_min(nearest, inside(SIMD3(corner.x, corner.y, corner.z), of: top))
                }
            }
            XCTAssertEqual(nearest.x, margin, accuracy: 0.003, "\(depth) m: the green starts 5 cm in along the top")
            XCTAssertEqual(nearest.y, margin, accuracy: 0.003, "\(depth) m: the green starts 5 cm in across the top")
            XCTAssertEqual(patch.areaSquareMeters, Double((0.733 - 2 * margin) * (depth - 2 * margin)), accuracy: 1e-4, "\(depth) m")
            for point in patch.points {
                XCTAssertGreaterThanOrEqual(inside(point, of: top).x, margin - 1e-4)
                XCTAssertGreaterThanOrEqual(inside(point, of: top).y, margin - 1e-4)
            }
            XCTAssertNotNil(MonitorPlacementTarget.target(in: patch, index: 0), "a \(depth) m shelf holds the sensor")
        }
    }

    // MARK: - S1: a target behind turns the big arrow to a side

    private let size = SIMD2<Float>(1194, 834)

    private func camera(at target: SIMD3<Float>) -> ViewCamera {
        ViewCamera.looking(from: SIMD3(0, 1.3, 0), at: target, verticalFOVRadians: 0.9, viewportSize: size)
    }

    func testATargetStraightBehindTurnsTheBigArrowToASideNotDown() throws {
        let looking = camera(at: SIMD3(0, 1.2, -2))
        let behind = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: [], spot: SIMD3(0.05, 0.75, 3), isClose: false))
        XCTAssertNotNil(behind.behindTurn, "a target behind: turn")
        XCTAssertNotEqual(behind.pointer.angle, .pi / 2, accuracy: 0.1, "not the down arrow")
        let atASide = behind.pointer.position.x < size.x / 4 || behind.pointer.position.x > size.x * 3 / 4
        XCTAssertTrue(atASide, "at a side edge: \(behind.pointer.position)")
        // A small wobble the other way past straight behind keeps the side.
        let wobble = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: [], spot: SIMD3(-0.2, 0.75, 3), isClose: false,
                                                       lastBehindTurn: behind.behindTurn))
        XCTAssertEqual(wobble.behindTurn, behind.behindTurn, "no flip near straight behind")
        // Well past it (more than 15 degrees), the shorter turn wins.
        let past = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: [], spot: SIMD3(behind.behindTurn == .right ? -1.5 : 1.5, 0.75, 3),
                                                     isClose: false, lastBehindTurn: behind.behindTurn))
        XCTAssertNotEqual(past.behindTurn, behind.behindTurn)
        // A target in front and below is still the down arrow.
        let below = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera(at: SIMD3(0, 1.3, -2)), strip: [], spot: SIMD3(0, 0, -0.6), isClose: false))
        XCTAssertNil(below.behindTurn)
        XCTAssertEqual(below.pointer.angle, .pi / 2, accuracy: 0.2, "tilt down")
    }

    // MARK: - S5: a spot behind a wall is not in view

    func testASpotOnTheScreenBehindAWallStillGetsTheBigArrow() throws {
        let looking = camera(at: SIMD3(0, 1.2, -2))
        let spot = SIMD3<Float>(0.2, 0.75, -2.5)
        // The way round by a door to the right, out of view.
        let strip: [SIMD3<Float>] = [SIMD3(2, 0.02, 0), SIMD3(4, 0.02, 0)]
        XCTAssertNil(CO2GuideTurnCue.cue(camera: looking, strip: strip, spot: spot, isClose: false), "the spot in view")
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: strip, spot: spot, isClose: false, spotIsBehindAWall: true))
        XCTAssertEqual(cue.kind, .toTheArrows, "the wall hides the spot: turn to the arrows")
        XCTAssertEqual(cue.pointer.side, .right)
    }

    // MARK: - S6: one VoiceOver label that says what the big arrow points at

    func testTheBigArrowsLabelNamesWhatItPointsAt() throws {
        let looking = camera(at: SIMD3(0, 1.2, -2))
        let arrows = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: [SIMD3(2, 0.02, 0), SIMD3(4, 0.02, 0)], spot: SIMD3(0, 0.75, 4), isClose: false))
        XCTAssertEqual(arrows.kind, .toTheArrows)
        XCTAssertEqual(CO2GuideTurnCue.label(for: arrows), CO2GuideText.arrowsDirection(arrows.pointer.side))
        XCTAssertEqual(CO2GuideTurnCue.label(for: arrows), "Arrows to your right")
        let spot = try XCTUnwrap(CO2GuideTurnCue.cue(camera: looking, strip: [], spot: SIMD3(-3, 0.75, 0), isClose: true))
        XCTAssertEqual(CO2GuideTurnCue.label(for: spot), "Green spot to your left")
        for text in CO2GuideText.arrowsDirectionTexts { XCTAssertTrue(AppMessage.co2GuideTurnCue.texts.contains(text)) }
    }

    // MARK: - S3: the spot moved to where the sensor fits takes the route with it

    func testAMovedSpotMovesTheTargetsDistanceAndAsksForANewRoute() {
        let target = MonitorPlacementTarget(position: SIMD3(1, 0.9, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                            roomMeters: 0.2, areaSquareMeters: 0.5, isBest: true)
        var targeting = CO2GuideTargeting(targets: [target])
        XCTAssertFalse(MonitorPlacementTarget.footingMovesTheRoute(from: target.position, to: SIMD3(1.2, 0.9, 0)), "20 cm: the same route")
        XCTAssertTrue(MonitorPlacementTarget.footingMovesTheRoute(from: target.position, to: SIMD3(2.2, 0.9, 0)), "1.2 m along the counter")
        targeting.moveSpot(to: SIMD3(2.2, 0.9, 0))
        XCTAssertEqual(targeting.target?.position, SIMD3(2.2, 0.9, 0))
        XCTAssertEqual(targeting.distance(from: SIMD3(2.2, 1.3, 1)) ?? 0, 1, accuracy: 1e-5, "the phases measure from where the sensor goes")
    }

    // MARK: - S4: the read outline cuts only the side seen through, once every point was looked at

    func testSeeingHalfADeskFirstNeverRefusesTheSpotAndTheFrontKeepsItsGreen() throws {
        let floorY = LiveTopsRoom.floorY
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.8, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let desk = LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.1...1.7)
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        // First only the left half is on the screen.
        LiveTopsRoom.look(&live, from: SIMD3(1.2, floorY + 1.5, 0.6), at: [desk], start: 0, seconds: 6, inView: { $0.x < 1.4 })
        XCTAssertFalse(live.refuses(target, shown: live.shown(spots)), "half the desk read: the spot stays")
        XCTAssertFalse(live.shown(spots).patches.flatMap(\.rectangles).isEmpty, "and so does its green")
        // Then all of it.
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: [desk], start: 6, seconds: 15)
        let shown = live.shown(spots)
        XCTAssertFalse(live.refuses(target, shown: shown))
        // The front, which nothing saw through, keeps its green 5 cm in from the box's front edge.
        let front = shown.patches.flatMap(\.rectangles).map { rectangle -> Float in
            let matrix = rectangle.transform.simdMatrix
            return [(-1, -1), (1, 1)].map { (a: Float, b: Float) in (matrix * SIMD4<Float>(a * rectangle.width / 2, 0, b * rectangle.depth / 2, 1)).z }.min()!
        }.min() ?? 0
        XCTAssertEqual(front, 1.1 + MonitorPlacementSpots.edgeMarginMeters, accuracy: 0.006)
    }

    // MARK: - S7: the faint strip only in the person's own space

    func testTheFaintStripEndsAtTheDoorwayOutOfThePersonsRoom() throws {
        // Two rooms, x 0 to 4 and 4 to 8, a door in the wall between at z 1.0 to 1.9.
        var surfaces = try [SIMD2<Float>(0, 0), SIMD2(8, 0), SIMD2(8, 4), SIMD2(0, 4)].enumerated().map { index, corner in
            try wall(from: corner, to: [SIMD2<Float>(8, 0), SIMD2(8, 4), SIMD2(0, 4), SIMD2(0, 0)][index])
        }
        surfaces.append(try wall(from: SIMD2(4, 0), to: SIMD2(4, 4)))
        surfaces.append(RoomSurface(kind: .floor, transform: try flat(4, 0, 2), dimensions: CodableVector3(x: 8, y: 4, z: 0)))
        surfaces.append(RoomSurface(kind: .door, transform: try transform(4, 1.0, 1.45).rotatedAboutWorldY(radians: -.pi / 2),
                                    dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0)))
        let desk = RoomObject(category: "table", transform: try transform(7.5, 0.375, 3.0), dimensions: CodableVector3(x: 0.6, y: 0.75, z: 1.2))
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [desk], capturedAt: date)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(7.5, 0.75, 3.0), targetObjectID: desk.id))
        let person = SIMD3<Float>(1.0, 1.3, 3.0)
        let way = try XCTUnwrap(guide.way(from: person))
        let rounded = GuideRibbon.rounded(way.points)
        let total = zip(rounded, rounded.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        let ownSpace = guide.ownSpaceMeters(along: way.points, from: person)
        XCTAssertLessThan(ownSpace, total - 1, "not on through the wall into the next room")
        let doorAt = SensorSpotWay(points: rounded, chevrons: []).lookAhead(from: rounded[0], meters: ownSpace)
        XCTAssertEqual(doorAt.x, 4, accuracy: 0.25, "it ends at the doorway")
        let faint = try XCTUnwrap(GuideRibbon.drawing(along: way.points, fromMeters: 0.4, toMeters: ownSpace))
        XCTAssertEqual(faint.startMeters + faint.lengthMeters, ownSpace, accuracy: 0.01, "the faint copy stops there")
        // Through the doorway into the next room, the next room is the person's own space.
        // Second review m3: in the doorway itself, just past its line.
        let inTheDoorway = SIMD3<Float>(4.1, 1.3, 1.45)
        XCTAssertGreaterThan(guide.ownSpaceMeters(along: way.points, from: inTheDoorway), total - 0.3)
    }

    // MARK: - m1: the ring marks the spot only where no sensor stands

    func testTheRingMarksTheSpotWhileTheSensorStandsElsewhere() {
        XCTAssertTrue(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: 0.6, isPlaced: false), "the aim is on another table")
        XCTAssertTrue(GuideRing.isShown(stage: .offGreen, ghostDistanceFromSpotMeters: nil, isPlaced: false))
        XCTAssertFalse(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: 0.05, isPlaced: false), "never round the sensor")
        XCTAssertFalse(GuideRing.isShown(stage: .far, ghostDistanceFromSpotMeters: nil, isPlaced: false))
        XCTAssertFalse(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: 0.6, isPlaced: true))
    }

    // MARK: - m2: an old way is given up once the person is far from it

    func testAnOldWayIsKeptOnlyWhileThePersonIsNearIt() {
        let old = SensorSpotWay(points: [SIMD3(0, 0, 0), SIMD3(4, 0, 0)], chevrons: [])
        XCTAssertEqual(SensorSpotWaySearch.kept(nil, old: old, person: SIMD3(3.8, 1.3, 0.3)), old, "by the spot along the way")
        XCTAssertNil(SensorSpotWaySearch.kept(nil, old: old, person: SIMD3(3.8, 1.3, 1.5)), "came round the other side of the table")
    }
}
