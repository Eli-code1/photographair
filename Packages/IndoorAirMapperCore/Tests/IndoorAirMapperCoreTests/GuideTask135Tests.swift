import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 135 (the owner's Tester room, build 103): the scan drew a narrow storage shelf 0.96 m long, the real shelf is
/// shorter, and ARKit's plane of the real top (0.80 x 0.38 m) was there from the moment the live top was found. The
/// green stayed on the whole box for 12 seconds, 13 cm past the plane, until a look happened to see past the real end.
/// Made-up rooms only (`LiveTopsRoom`); the numbers are the log's, typed in by hand.
final class GuideTask135Tests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    /// The shelf box as the scan drew it: 0.964 m along x, 0.313 m deep, its top 0.971 m over the floor.
    private func shelfRoom() throws -> (shelf: RoomObject, geometry: RoomGeometry, spots: MonitorPlacementSpots) {
        let shelf = try LiveTopsRoom.standing("storage", x: 1.5, z: 1.5, width: 0.964, depth: 0.313, height: 0.971)
        let geometry = try LiveTopsRoom.room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertFalse(spots.patches.filter { $0.objectID == shelf.id }.isEmpty, "the scan's green on the shelf box")
        return (shelf, geometry, spots)
    }

    /// The real top, 4.9 cm under the box top, and ARKit's plane of it: 0.80 x 0.38 m with its middle `offset` along
    /// the shelf from the box's middle.
    private func realTop(offset: Float, width: Float = 0.8, depth: Float = 0.38, dy: Float = 0) -> (LiveTopsRoom.Surface, LevelPlane) {
        let y = floorY + 0.922
        let center = SIMD3<Float>(1.5 + offset, y + dy, 1.5)
        let surface = LiveTopsRoom.Surface(y: y, x: (center.x - width / 2)...(center.x + width / 2), z: (1.5 - depth / 2)...(1.5 + depth / 2))
        return (surface, LevelPlane(center: center, alongX: SIMD3(1, 0, 0), width: width, depth: depth, kind: "none"))
    }

    /// Looks one at a time, ten a second, from where the person stands in front of the shelf, until the shelf's top is
    /// found. Rays straight down meet nothing, as the live tops saw on the iPad: nothing sees past the real end.
    private func lookUntilFound(_ live: inout MonitorSpotLiveTops, shelf: RoomObject, surfaces: [LiveTopsRoom.Surface],
                                planes: [LevelPlane]) -> Bool {
        let camera = SIMD3<Float>(1.5, floorY + 1.35, 0.95)
        for step in 0..<200 {
            live.planesSeen(planes)
            LiveTopsRoom.look(&live, from: camera, at: surfaces, start: Double(step) * 0.1, seconds: 0.1, castsStraightDown: false)
            if case .found = live.state(of: shelf.id) { return true }
        }
        return false
    }

    private func corners(of rectangle: MonitorPlacementPatch.Rectangle) -> [SIMD3<Float>] {
        let m = rectangle.transform.simdMatrix
        return [(-1, -1), (-1, 1), (1, -1), (1, 1)].map { a, b in
            let world = m * SIMD4<Float>(Float(a) * rectangle.width / 2, 0, Float(b) * rectangle.depth / 2, 1)
            return SIMD3(world.x, world.y, world.z)
        }
    }

    // MARK: - The green and the spot on the real top at the first update

    func testAShelfBoxLongerThanTheRealShelfDrawsGreenAndTheSpotOnlyOnThePlaneTheMomentTheTopIsFound() throws {
        let (shelf, geometry, spots) = try shelfRoom()
        // The plane covers the box's right half only (its middle 0.45 m right of the box's), so the scan's best spot,
        // in the middle of the box, lies past the real end.
        let (surface, plane) = realTop(offset: 0.45)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: [plane]), "the real top is found")
        let shown = live.shown(spots)
        let green = shown.patches.filter { $0.objectID == shelf.id }.flatMap(\.rectangles)
        XCTAssertFalse(green.isEmpty, "the green is drawn on the real top")
        for rectangle in green {
            for corner in corners(of: rectangle) {
                XCTAssertTrue(plane.holds(corner), "every bit of the green lies on the plane, at the first update: \(corner)")
            }
        }
        // The spot (and so the pin, the see-through sensor, the ring, Place Here and the route) moves there at once.
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == shelf.id })
        XCTAssertFalse(plane.holds(target.position), "the scan's spot was past the real end")
        let footing = try XCTUnwrap(MonitorPlacementTarget.footing(of: target, in: shown), "the whole sensor fits on the real top")
        for corner in SensorGhost.corners(at: footing, alongX: target.alongX) {
            XCTAssertTrue(plane.holds(corner), "the whole sensor stands on the plane")
        }
        let followed = try XCTUnwrap(MonitorPlacementTarget.followedSpot(of: target, in: shown), "the spot moves at the first update")
        XCTAssertEqual(simd_distance(SIMD2(followed.x, followed.z), SIMD2(footing.x, footing.z)), 0, accuracy: 1e-5)
        XCTAssertFalse(live.refuses(target, shown: shown), "the shelf keeps its spot")
        XCTAssertEqual(footing.y, floorY + 0.922, accuracy: 0.005, "on the real top's height")
    }

    func testThePlaneOfTheLogOffsetThirteenCentimetresKeepsTheGreenOnIt() throws {
        // The log's own picture: the plane's middle 13 cm along from the green's middle (offWidth=0.132 m).
        let (shelf, geometry, spots) = try shelfRoom()
        let (surface, plane) = realTop(offset: 0.13)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: [plane]))
        let shown = live.shown(spots)
        let green = shown.patches.filter { $0.objectID == shelf.id }.flatMap(\.rectangles)
        XCTAssertFalse(green.isEmpty)
        let compared = try XCTUnwrap(GreenAgainstThePlane.compare(green, planes: [plane]))
        XCTAssertEqual(compared.insideShare, 1, accuracy: 1e-5, "inside=1.00 from the first update, not 0.82 for 12 s")
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == shelf.id })
        let footing = try XCTUnwrap(MonitorPlacementTarget.footing(of: target, in: shown))
        XCTAssertTrue(SensorGhost.corners(at: footing, alongX: target.alongX).allSatisfy(plane.holds))
    }

    func testPlanesThatChangeNothingDoNotRedrawAndTheFirstCutDoes() throws {
        let (shelf, geometry, spots) = try shelfRoom()
        let (surface, plane) = realTop(offset: 0.4)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        // Found with no plane yet: the green lies on the whole box, as before.
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: []))
        XCTAssertTrue(live.planesSeen([plane]), "the plane leaves part of the green out: redrawn")
        XCTAssertFalse(live.planesSeen([plane]), "the same plane again: nothing to redraw")
        XCTAssertGreaterThan(live.partsOffItsPlanes(of: shelf.id), 0, "for the recorder")
        let green = live.shown(spots).patches.filter { $0.objectID == shelf.id }.flatMap(\.rectangles)
        XCTAssertTrue(green.flatMap(corners(of:)).allSatisfy(plane.holds))
        live.startAgain()
        XCTAssertEqual(live.partsOffItsPlanes(of: shelf.id), 0, "the planes of the old position are forgotten")
    }

    // MARK: - A plane says where the top is only when it agrees with the readings

    func testAPlaneSmallerThanWhereTheTopWasReadCutsNothing() throws {
        // ARKit's plane is still growing: 30 cm square at the right end, while the looks read the top all along it.
        let (shelf, geometry, spots) = try shelfRoom()
        let (surface, _) = realTop(offset: 0, width: 1.0)
        let (_, small) = realTop(offset: 0.3, width: 0.3, depth: 0.3)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: [small]))
        var noPlane = live
        noPlane.planesSeen([])
        XCTAssertEqual(live.shown(spots), noPlane.shown(spots), "drawn as with no plane")
        XCTAssertEqual(live.partsOffItsPlanes(of: shelf.id), 0)
    }

    func testAPlaneAtAnotherHeightCutsNothing() throws {
        // A shelf 10 cm under the top (inside the unit) has its own plane; it says nothing about the top's ends.
        let (shelf, geometry, spots) = try shelfRoom()
        let (surface, _) = realTop(offset: 0, width: 1.0)
        let (_, lower) = realTop(offset: 0.4, dy: -0.1)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: [lower]))
        XCTAssertEqual(live.partsOffItsPlanes(of: shelf.id), 0)
    }

    // MARK: - The spot follows the footing at once, however short the move

    func testASpotMovesToWhereTheSensorFitsEvenTenCentimetresAwayAndKeepsItsRoute() throws {
        let counter = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.6, height: 0.9)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([counter]), vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        // The live top drew only 24 cm of the counter, starting 3 cm to one side of the spot.
        var patches = spots.patches
        let kept = MonitorPlacementPatch.Inset(transform: try LiveTopsRoom.transform(target.position.x + 0.15, target.position.y, 1.5),
                                               halfSize: SIMD2(0.12, 0.25))
        patches[0] = patches[0].cut(at: kept)
        patches[0].points = patches[0].points.filter { point in patches[0].rectangles.contains { $0.contains(point) } }
        let shown = MonitorPlacementSpots(patches: patches, fallback: nil)
        let moved = try XCTUnwrap(MonitorPlacementTarget.followedSpot(of: target, in: shown), "the spot moves at once")
        let distance = simd_distance(SIMD2(moved.x, moved.z), SIMD2(target.position.x, target.position.z))
        XCTAssertGreaterThan(distance, MonitorPlacementTarget.footingMovesSpotMeters)
        XCTAssertLessThan(distance, MonitorPlacementTarget.footingMovesRouteMeters, "a short move")
        XCTAssertFalse(MonitorPlacementTarget.footingMovesTheRoute(from: target.position, to: moved), "the way is kept, its last step re-aimed")
        XCTAssertNil(MonitorPlacementTarget.followedSpot(of: target, in: spots), "room at the spot: it stays")
    }

    // MARK: - Room 96ECB1A8: a refused spot stays refused

    private func twoSpots() -> [MonitorPlacementTarget] {
        [MonitorPlacementTarget(position: SIMD3(0, 1.1, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 0,
                                roomMeters: 0.07, areaSquareMeters: 0.22, isBest: true),
         MonitorPlacementTarget(position: SIMD3(2, 0.76, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: 1,
                                roomMeters: 0.17, areaSquareMeters: 0.39, isBest: false)]
    }

    func testTheAimRestingOnARefusedSpotsGreenNeverTakesTheGuideBackThere() {
        let targets = twoSpots()
        var targeting = CO2GuideTargeting(targets: targets)
        let refused = targets[0].objectID
        XCTAssertEqual(targeting.leaveARefusedSpot({ $0.objectID == refused }, person: nil, now: 0), .liveTopRefused)
        XCTAssertEqual(targeting.index, 1)
        // The person stands by the first table, the aim resting on its green for 2 s: in the log the guide went back,
        // the next redraw refused it again, and so on three times in 7 seconds.
        let person = SIMD3<Float>(0.3, 1.4, -0.6)
        var now: TimeInterval = 0.1
        var reasons: [CO2GuideTargeting.Reason] = []
        while now < 2.1 {
            if let reason = targeting.update(person: person, aim: .green, aimedPatch: 0, now: now) { reasons.append(reason) }
            if let reason = targeting.leaveARefusedSpot({ $0.objectID == refused }, person: person, now: now) { reasons.append(reason) }
            now += 1.0 / 15
        }
        XCTAssertEqual(reasons, [], "no flipping between the two spots")
        XCTAssertEqual(targeting.index, 1)
        XCTAssertFalse(targeting.canGoToAnotherSpot, "Another Spot would only lead back to the refused one")
        XCTAssertFalse(targeting.anotherSpot(person: person, now: now))
    }

    func testARefusedSpotComesBackOnlyWhenTheReadingsAllowItAgain() {
        let targets = twoSpots()
        var targeting = CO2GuideTargeting(targets: targets)
        let refused = targets[0].objectID
        targeting.leaveARefusedSpot({ $0.objectID == refused }, person: nil, now: 0)
        // A new reading gives the first table room for the sensor: the redraw allows it, and the aim may take it.
        XCTAssertNil(targeting.leaveARefusedSpot({ _ in false }, person: nil, now: 1))
        let person = SIMD3<Float>(0.3, 1.4, -0.6)
        var now: TimeInterval = 1.1
        var reason: CO2GuideTargeting.Reason?
        while now < 2.1, reason == nil {
            reason = targeting.update(person: person, aim: .green, aimedPatch: 0, now: now)
            now += 1.0 / 15
        }
        XCTAssertEqual(reason, .aimRested)
        XCTAssertEqual(targeting.index, 0)
    }

    // MARK: - The support probe says what each ray met

    func testTheSupportLineCountsRaysThatMetSomethingOverTheGreen() throws {
        let points: [SIMD3<Float>] = [SIMD3(0, 0.9, 0), SIMD3(0.15, 0.9, 0), SIMD3(0.3, 0.9, 0), SIMD3(0.45, 0.9, 0)]
        let hits: [SIMD3<Float>?] = [SIMD3(0, 0.91, 0), SIMD3(0.15, 0.96, 0), nil, SIMD3(0.45, 0.2, 0)]
        let result = GreenSupport.judge(points: points, hits: hits)
        XCTAssertEqual(result.probed, 4)
        XCTAssertEqual(result.supported, 1)
        XCTAssertEqual(result.over, 1, "one ray met something 6 cm over the green (a thing on the top, a hand)")
        XCTAssertEqual(result.missed, 1, "one ray met nothing")
        XCTAssertEqual(GreenSupport.heightsLine(points: points, hits: hits), "+0.01,+0.06,none,-0.70")
    }
}
