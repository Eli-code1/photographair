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

    /// Fix round 1 (I1): a plane takes green away only where the camera has looked, so after the top is found the
    /// looks go on for `seconds` (ten a second, every point in view) before the green is judged.
    private func lookOn(_ live: inout MonitorSpotLiveTops, surfaces: [LiveTopsRoom.Surface], planes: [LevelPlane], seconds: TimeInterval) {
        let camera = SIMD3<Float>(1.5, floorY + 1.35, 0.95)
        for step in 0..<Int((seconds * 10).rounded()) {
            live.planesSeen(planes)
            LiveTopsRoom.look(&live, from: camera, at: surfaces, start: 100 + Double(step) * 0.1, seconds: 0.1, castsStraightDown: false)
        }
    }

    private func corners(of rectangle: MonitorPlacementPatch.Rectangle) -> [SIMD3<Float>] {
        let m = rectangle.transform.simdMatrix
        return [(-1, -1), (-1, 1), (1, -1), (1, 1)].map { a, b in
            let world = m * SIMD4<Float>(Float(a) * rectangle.width / 2, 0, Float(b) * rectangle.depth / 2, 1)
            return SIMD3(world.x, world.y, world.z)
        }
    }

    // MARK: - The green and the spot on the real top at the first update

    func testAShelfBoxLongerThanTheRealShelfDrawsGreenAndTheSpotOnlyOnThePlaneWithinASecondOfFindingTheTop() throws {
        let (shelf, geometry, spots) = try shelfRoom()
        // The plane covers the box's right half only (its middle 0.45 m right of the box's), so the scan's best spot,
        // in the middle of the box, lies past the real end.
        let (surface, plane) = realTop(offset: 0.45)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: [plane]), "the real top is found")
        // Fix round 1 (I1): within a second, once every point in view had its look (it was 12 s on the iPad).
        lookOn(&live, surfaces: [surface], planes: [plane], seconds: 1)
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
        lookOn(&live, surfaces: [surface], planes: [plane], seconds: 1)
        let shown = live.shown(spots)
        let green = shown.patches.filter { $0.objectID == shelf.id }.flatMap(\.rectangles)
        XCTAssertFalse(green.isEmpty)
        let compared = try XCTUnwrap(GreenAgainstThePlane.compare(green, planes: [plane]))
        XCTAssertEqual(compared.insideShare, 1, accuracy: 1e-5, "inside=1.00 within a second, not 0.82 for 12 s")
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
        lookOn(&live, surfaces: [surface], planes: [], seconds: 1)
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
        lookOn(&live, surfaces: [surface], planes: [small], seconds: 1)
        XCTAssertEqual(live.partsOffItsPlanes(of: shelf.id), 0, "drawn as with no plane")
    }

    func testAPlaneAtAnotherHeightCutsNothing() throws {
        // Fix round 1 (m4): a shelf 6 cm under the top (inside the unit) has its own plane, over the real top's right
        // half only and holding every place the top was read at (the readings rule alone wouldn't stop it).
        let (shelf, geometry, spots) = try shelfRoom()
        let (surface, _) = realTop(offset: 0.45)
        let (_, lower) = realTop(offset: 0.45, dy: -0.06)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertTrue(lookUntilFound(&live, shelf: shelf, surfaces: [surface], planes: [lower]))
        lookOn(&live, surfaces: [surface], planes: [lower], seconds: 1)
        XCTAssertEqual(live.partsOffItsPlanes(of: shelf.id), 0)
        var level = live
        let (_, same) = realTop(offset: 0.45)
        level.planesSeen([same])
        XCTAssertGreaterThan(level.partsOffItsPlanes(of: shelf.id), 0, "the same plane at the top's own height does cut")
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

    // MARK: - Fix round 1

    private func longTable() throws -> (RoomObject, RoomGeometry, MonitorPlacementSpots) {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.8, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        return (table, geometry, MonitorPlacementSpots.find(geometry: geometry, vents: []))
    }

    private func tablePlane(fromX: Float, toX: Float, y: Float, depth: Float = 0.8) -> LevelPlane {
        LevelPlane(center: SIMD3((fromX + toX) / 2, y, 1.5), alongX: SIMD3(1, 0, 0), width: toX - fromX, depth: depth, kind: "table")
    }

    /// I1 (the review's probe A): a 2 m table, the person at its near end. The first readings and ARKit's young plane
    /// cover only the near 0.8 m. Nothing takes the far green away, so the spot stays where the scan put it.
    func testAYoungPlaneOverTheNearEndOfALongTableKeepsTheFarGreenAndTheSpot() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        for (i, (x, z)) in [(Float(0.70), Float(1.50)), (0.90, 1.30), (1.10, 1.65)].enumerated() {
            live.read(SIMD3(x, y, z), normal: LiveTopsRoom.up, from: .probe, at: Double(i) * 0.1)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        live.planesSeen([tablePlane(fromX: 0.5, toX: 1.3, y: y)])
        let far = live.shown(spots).patches.flatMap(\.points).map(\.x).max() ?? 0
        XCTAssertGreaterThan(far, 1.9, "the far end's green stays")
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        XCTAssertNil(MonitorPlacementTarget.followedSpot(of: target, in: live.shown(spots)), "the scan's spot stays")
    }

    /// I1: probes looked only at the near end (the far end out of view): the far green stays.
    func testOnlyGreenWhoseProbePointWasLookedAtIsCutByThePlane() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let near = tablePlane(fromX: 0.5, toX: 1.3, y: y)
        let surface = LiveTopsRoom.Surface(y: y, x: 0.5...2.5, z: 1.1...1.9)
        let camera = SIMD3<Float>(0.6, y + 0.6, 0.8)
        let nearEnd: (SIMD3<Float>) -> Bool = { $0.x < 1.3 }
        for step in 0..<30 {
            live.planesSeen([near])
            LiveTopsRoom.look(&live, from: camera, at: [surface], start: Double(step) * 0.1, seconds: 0.1, inView: nearEnd, castsStraightDown: false)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found on the near end") }
        let far = live.shown(spots).patches.filter { $0.objectID == table.id }.flatMap(\.points).map(\.x).max() ?? 0
        XCTAssertGreaterThan(far, 1.9, "green the camera hasn't looked at stays")
    }

    /// I1: a spot moved by a cut goes back to the scan's most room spot once the green under that spot is back.
    func testASpotMovedByACutGoesBackToTheScansSpotWhenItsGreenReturns() throws {
        let counter = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.6, height: 0.9)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([counter]), vents: [])
        let planned = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var patches = spots.patches
        let kept = MonitorPlacementPatch.Inset(transform: try LiveTopsRoom.transform(planned.position.x + 0.55, planned.position.y, 1.5),
                                               halfSize: SIMD2(0.5, 0.25))
        patches[0] = patches[0].cut(at: kept)
        patches[0].points = patches[0].points.filter { point in patches[0].rectangles.contains { $0.contains(point) } }
        let cut = MonitorPlacementSpots(patches: patches, fallback: nil)
        let away = try XCTUnwrap(MonitorPlacementTarget.followedSpot(of: planned, planned: planned, in: cut))
        var moved = planned
        moved.position = away
        XCTAssertNil(MonitorPlacementTarget.followedSpot(of: moved, planned: planned, in: cut), "it stays while the cut stands")
        let back = try XCTUnwrap(MonitorPlacementTarget.followedSpot(of: moved, planned: planned, in: spots), "the green is back")
        XCTAssertEqual(simd_distance(SIMD2(back.x, back.z), SIMD2(planned.position.x, planned.position.z)), 0, accuracy: 1e-5)
        var targeting = CO2GuideTargeting(targets: [planned])
        targeting.moveSpot(to: away)
        XCTAssertEqual(targeting.plannedTarget?.position, planned.position, "the scan's spot is kept")
    }

    /// I2 (the review's probe B): ARKit's plane edge wobbling 1 cm each way redraws the green at most once.
    func testAPlaneEdgeWobblingACentimetreRedrawsAtMostOnce() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let surface = LiveTopsRoom.Surface(y: y, x: 0.5...2.5, z: 1.1...1.9)
        for step in 0..<40 {
            LiveTopsRoom.look(&live, from: SIMD3(1.5, y + 0.6, 0.8), at: [surface], start: Double(step) * 0.1, seconds: 0.1, castsStraightDown: false)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        var redraws = 0
        for step in 0..<10 {
            let half: Float = step % 2 == 0 ? 0.92 : 0.93
            if live.planesSeen([tablePlane(fromX: 1.5 - half, toX: 1.5 + half, y: y)]) { redraws += 1 }
        }
        XCTAssertLessThanOrEqual(redraws, 1)
        XCTAssertFalse(live.planesSeen([]), "a look with no planes keeps the last ones")
        XCTAssertFalse(live.planesSeen([tablePlane(fromX: 0.6, toX: 2.4, y: y + 0.004, depth: 0.79)]), "nor does a plane a little smaller")
    }

    /// m2: a reading 4 cm outside ARKit's plane says the plane is short there: it cuts nothing.
    func testAPlaneThatMissesAReadingCutsNothing() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let surface = LiveTopsRoom.Surface(y: y, x: 0.5...2.5, z: 1.1...1.9)
        for step in 0..<40 {
            LiveTopsRoom.look(&live, from: SIMD3(1.5, y + 0.6, 0.8), at: [surface], start: Double(step) * 0.1, seconds: 0.1, castsStraightDown: false)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        live.read(SIMD3(2.44, y, 1.5), normal: LiveTopsRoom.up, from: .probe, at: 5)
        live.planesSeen([tablePlane(fromX: 0.5, toX: 2.4, y: y)])
        XCTAssertEqual(live.partsOffItsPlanes(of: table.id), 0)
    }

    /// m1 (the review's probe C): Another Spot still reaches an allowed spot 30 cm from a refused one.
    func testAnotherSpotReachesAnAllowedSpotNextToARefusedOne() {
        func spot(_ x: Float, _ patch: Int) -> MonitorPlacementTarget {
            MonitorPlacementTarget(position: SIMD3(x, 0.8, 0), alongX: SIMD3(1, 0, 0), objectID: UUID(), patchIndex: patch,
                                   roomMeters: 0.1, areaSquareMeters: 0.2, isBest: patch == 0)
        }
        let targets = [spot(0, 0), spot(2, 1), spot(2.3, 2)]
        var targeting = CO2GuideTargeting(targets: targets)
        XCTAssertNil(targeting.leaveARefusedSpot({ $0.objectID == targets[1].objectID }, person: nil, now: 0))
        XCTAssertTrue(targeting.canGoToAnotherSpot)
        XCTAssertTrue(targeting.anotherSpot(person: nil, now: 1))
        XCTAssertEqual(targeting.index, 2)
    }

    /// m3: a spot given up for no room stays refused until its green changes, so the aim can't take it back.
    func testASpotGivenUpForNoRoomStaysRefusedUntilItsGreenChanges() {
        let targets = twoSpots()
        var targeting = CO2GuideTargeting(targets: targets)
        let green = [MonitorPlacementPatch.Rectangle(transform: .identity, width: 0.2, depth: 0.08)]
        targeting.giveUp(0, green: green)
        XCTAssertEqual(targeting.leaveARefusedSpot({ _ in false }, person: nil, now: 0), .liveTopRefused)
        let person = SIMD3<Float>(0.3, 1.4, -0.6)
        var now: TimeInterval = 0.1
        var reasons: [CO2GuideTargeting.Reason] = []
        while now < 2.1 {
            if let reason = targeting.update(person: person, aim: .green, aimedPatch: 0, now: now) { reasons.append(reason) }
            if let reason = targeting.leaveARefusedSpot({ _ in false }, person: person, now: now, greenOf: { $0 == 0 ? green : [] }) {
                reasons.append(reason)
            }
            now += 1.0 / 15
        }
        XCTAssertEqual(reasons, [], "no 4 s flip loop")
        XCTAssertEqual(targeting.index, 1)
        // The green under it changed (a new reading): judged again, and allowed.
        XCTAssertNil(targeting.leaveARefusedSpot({ _ in false }, person: person, now: 3, greenOf: { _ in [] }))
        XCTAssertFalse(targeting.refused.contains(0))
    }

    /// m6: the aim marker gives no "Good spot" over the green of a spot the guide refuses.
    func testTheAimOverARefusedSpotsGreenIsNotAGoodSpot() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let zones = MonitorPlacementZones(geometry: try LiveTopsRoom.room([table]), vents: [])
        let point = try XCTUnwrap(zones.spots.patches.first?.points.first)
        XCTAssertEqual(zones.aim(at: point)?.look, .good)
        XCTAssertNil(zones.aim(at: point, refusedPatches: [0]), "no verdict, as off the green")
    }
}
