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

    // MARK: - A room of the owner's: a refused spot stays refused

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

    /// I1 and fix round 2 F1 (the reviews' probes A and F): a 2 m table seen from its near end. Every point is on the
    /// screen and looked at, but the far looks, from over 2 m away, read nothing, and ARKit's plane is still young over
    /// the near 0.8 m. A look counts for the plane only when it met something in its point's column or was taken from
    /// within `closeMeters`, so the far green stays. Once the plane grows over the whole top, the green and the scan's
    /// spot come back.
    func testFarLooksThatReadNothingDoNotLetAYoungPlaneCutTheFarGreen() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let camera = SIMD3<Float>(0.3, y + 0.6, 1.5)
        let young = LevelPlane(center: SIMD3(0.9, y, 1.5), alongX: SIMD3(1, 0, 0), width: 0.8, depth: 0.8, kind: "table")
        func cast(_ ray: MonitorSpotLiveTops.ProbeRay) -> MonitorSpotLiveTops.Hit? {
            let p: SIMD3<Float>
            switch ray {
            case .fromTheCamera(let point): p = point
            case .straightDown(let origin): p = origin
            }
            return p.x < 1.3 ? MonitorSpotLiveTops.Hit(position: SIMD3(p.x, y, p.z), normal: LiveTopsRoom.up) : nil
        }
        var now: TimeInterval = 0
        while now < 3 {
            live.planesSeen([young])
            if let probe = live.nextProbe(at: now, from: camera, inView: { _ in true }) {
                live.probed(probe, hit: live.reading(for: probe, inView: { _ in true }, cast: cast), inView: true, at: now)
            }
            now += 0.1
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        let far = live.shown(spots).patches.flatMap(\.points).map(\.x).max() ?? 0
        XCTAssertGreaterThan(far, 1.9, "the far green stays while only a young plane says otherwise")
        // Fix round 3 (R1): the middle look, from 1.2 m, met nothing, so it says nothing: the scan's spot stays.
        let planned = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        XCTAssertNil(MonitorPlacementTarget.followedSpot(of: planned, planned: planned, in: live.shown(spots)), "the scan's spot stays put")
        live.planesSeen([LevelPlane(center: SIMD3(1.5, y, 1.5), alongX: SIMD3(1, 0, 0), width: 2.0, depth: 0.8, kind: "table")])
        let grown = live.shown(spots)
        XCTAssertGreaterThan(grown.patches.flatMap(\.points).map(\.x).max() ?? 0, 2.3, "the green is back")
        XCTAssertNil(MonitorPlacementTarget.followedSpot(of: planned, planned: planned, in: grown), "the scan's spot fits")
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

    /// I2 and fix round 2 F2 (the reviews' probes B and E): one held rectangle per ARKit plane, moved only when an edge
    /// moves more than `planeHoldMeters`, in or out. A 1 cm wobble of the plane's middle redraws nothing; a 3.5 cm
    /// wobble (the Tester log's, on a settled shelf) and back leaves the green 5 cm in from the real edge, never the
    /// union of the two.
    func testAPlaneWobblingItsMiddleNeitherRedrawsNorSpreadsTheGreen() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        // The real top: the table's middle 0.5 m (z 1.25 to 1.75).
        func cast(_ ray: MonitorSpotLiveTops.ProbeRay) -> MonitorSpotLiveTops.Hit? {
            let p: SIMD3<Float>
            switch ray {
            case .fromTheCamera(let point): p = point
            case .straightDown(let origin): p = origin
            }
            if (1.25...1.75).contains(p.z) { return MonitorSpotLiveTops.Hit(position: SIMD3(p.x, y, p.z), normal: LiveTopsRoom.up) }
            // Fix round 3 (R1): past the real edge the camera's ray goes on to the floor beyond (as on the Tester
            // shelf); the ray straight down meets nothing.
            guard case .fromTheCamera = ray else { return nil }
            return MonitorSpotLiveTops.Hit(position: SIMD3(p.x, floorY, p.z + 1.0), normal: LiveTopsRoom.up)
        }
        var now: TimeInterval = 0
        while now < 4 {
            if let probe = live.nextProbe(at: now, from: SIMD3(1.5, y + 0.6, 1.0), inView: { _ in true }) {
                live.probed(probe, hit: live.reading(for: probe, inView: { _ in true }, cast: cast), inView: true, at: now)
            }
            now += 0.1
        }
        for (i, x) in [Float(0.7), 1.5, 2.3].enumerated() {
            live.read(SIMD3(x, y, 1.5), normal: LiveTopsRoom.up, from: .probe, at: 5 + Double(i) * 0.1)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        func plane(middleZ: Float) -> LevelPlane {
            LevelPlane(center: SIMD3(1.5, y, middleZ), alongX: SIMD3(1, 0, 0), width: 2.0, depth: 0.5, kind: "table")
        }
        func farRow() -> Float { live.shown(spots).patches.flatMap(\.points).map(\.z).max() ?? 0 }
        XCTAssertTrue(live.planesSeen([plane(middleZ: 1.5)]))
        let onTheRealTop = farRow()
        XCTAssertLessThanOrEqual(onTheRealTop, 1.70 + 1e-3)
        var redraws = 0
        for step in 0..<10 where live.planesSeen([plane(middleZ: step % 2 == 0 ? 1.51 : 1.5)]) { redraws += 1 }
        XCTAssertEqual(redraws, 0, "a 1 cm wobble of the middle redraws nothing")
        live.planesSeen([plane(middleZ: 1.535)])
        live.planesSeen([plane(middleZ: 1.5)])
        XCTAssertLessThanOrEqual(farRow(), 1.70 + 1e-3, "cell middles stay 5 cm in from the real edge after the wobble")
        XCTAssertEqual(farRow(), onTheRealTop, accuracy: 1e-4)
        XCTAssertFalse(live.planesSeen([]), "a look with no planes keeps the last ones")
    }

    /// Fix round 2 F2: with ARKit's anchor known, its rectangle follows the anchor in and out: a plane that first spread
    /// 50 cm past the real end of the top (x 2.0) and then drew back takes the green back with it. Another anchor a
    /// frame leaves out goes only once a held plane covers it.
    func testEachAnchorHoldsItsOwnRectangleAndCanShrink() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let surface = LiveTopsRoom.Surface(y: y, x: 0.5...2.0, z: 1.1...1.9)
        for step in 0..<40 {
            LiveTopsRoom.look(&live, from: SIMD3(1.5, y + 0.6, 0.8), at: [surface], start: Double(step) * 0.1, seconds: 0.1, castsStraightDown: false)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        let anchor = UUID(), other = UUID()
        func plane(_ id: UUID, fromX: Float, toX: Float) -> LevelPlane {
            LevelPlane(center: SIMD3((fromX + toX) / 2, y, 1.5), alongX: SIMD3(1, 0, 0), width: toX - fromX, depth: 0.8, kind: "table", anchorID: id)
        }
        live.planesSeen([plane(anchor, fromX: 0.5, toX: 2.5), plane(other, fromX: 0.5, toX: 0.9)])
        XCTAssertEqual(live.partsOffItsPlanes(of: table.id), 0, "the whole top")
        // Fix round 3 (R2): a plane drawing back moves its edge only once the new place has lasted `planeHoldSeconds`.
        live.planesSeen([plane(anchor, fromX: 0.5, toX: 2.0)], at: 10)
        XCTAssertEqual(live.partsOffItsPlanes(of: table.id), 0, "not yet")
        live.planesSeen([plane(anchor, fromX: 0.5, toX: 2.0)], at: 10 + MonitorSpotLiveTops.planeHoldSeconds)
        let far = live.shown(spots).patches.flatMap(\.points).map(\.x).max() ?? 0
        XCTAssertLessThanOrEqual(far, 1.95 + 1e-3, "the anchor drew back 50 cm, and the green with it")
        XCTAssertGreaterThan(live.partsOffItsPlanes(of: table.id), 0)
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

    // MARK: - Fix round 2

    /// F3 (the review's probe G): the return to the scan's spot waits until the whole sensor has fitted there for
    /// `CO2GuideTargeting.returnHoldSeconds`, so green coming and going under it doesn't move the spot each time.
    func testTheReturnToTheScansSpotWaitsForItsGreenToHold() throws {
        let counter = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.6, height: 0.9)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([counter]), vents: [])
        let planned = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var patches = spots.patches
        let kept = MonitorPlacementPatch.Inset(transform: try LiveTopsRoom.transform(planned.position.x + 0.55, planned.position.y, 1.5),
                                               halfSize: SIMD2(0.5, 0.25))
        patches[0] = patches[0].cut(at: kept)
        patches[0].points = patches[0].points.filter { point in patches[0].rectangles.contains { $0.contains(point) } }
        let cut = MonitorPlacementSpots(patches: patches, fallback: nil)
        var targeting = CO2GuideTargeting(targets: [planned])
        var moves = 0
        for step in 0..<6 where targeting.followTheFooting(in: step % 2 == 0 ? cut : spots, now: Double(step) * 0.2) != nil { moves += 1 }
        XCTAssertEqual(moves, 1, "one move off the cut, none back while the green comes and goes")
        var back: SIMD3<Float>?
        var now: TimeInterval = 1.2
        while back == nil, now < 4 {
            back = targeting.followTheFooting(in: spots, now: now)
            now += 0.1
        }
        let returned = try XCTUnwrap(back, "the green held under the scan's spot: back there")
        XCTAssertEqual(simd_distance(SIMD2(returned.x, returned.z), SIMD2(planned.position.x, planned.position.z)), 0, accuracy: 1e-5)
        XCTAssertGreaterThanOrEqual(now - 1.2, CO2GuideTargeting.returnHoldSeconds - 0.1 - 1e-6)
        XCTAssertEqual(targeting.target?.position.x ?? 0, planned.position.x, accuracy: 1e-5)
    }

    /// F4: the green of a spot refused for no room for the whole sensor isn't drawn; the others are, in their places.
    func testTheGreenOfARefusedSpotIsNotDrawn() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.0, z: 1.5, width: 1.0, depth: 0.6, height: 0.75)
        let desk = try LiveTopsRoom.standing("table", x: 2.3, z: 1.5, width: 0.6, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table, desk]), vents: [])
        XCTAssertGreaterThanOrEqual(spots.patches.count, 2)
        let drawn = spots.hiding([0])
        XCTAssertEqual(drawn.patches.count, spots.patches.count, "the list keeps its places")
        XCTAssertTrue(drawn.patches[0].rectangles.isEmpty)
        XCTAssertTrue(drawn.patches[0].outline.isEmpty)
        XCTAssertEqual(drawn.patches[1], spots.patches[1])
        XCTAssertEqual(spots.hiding([]), spots)
    }

    // MARK: - Fix round 2: rooms saved with sizes no room has (from task 143's helper)

    func testATopWithASizeNoFurnitureHasGetsNoGrid() throws {
        let huge = RoomObject(category: "table", transform: try LiveTopsRoom.transform(0, 0, 0), dimensions: CodableVector3(x: 500, y: 0.75, z: 500))
        XCTAssertNil(TopGrid(huge), "500 m by 500 m: no grid of a hundred million cells")
        XCTAssertTrue(MonitorPlacementSpots.cellMiddles(across: 500, spacing: MonitorPlacementSpots.gridSpacingMeters).isEmpty)
        XCTAssertEqual(MonitorPlacementSpots.cellMiddles(across: 1, spacing: 0.05).count, 20, "a real top as before")
    }

    func testTheGuidesFloorPlanOfARoomNoRoomIsAsWideGivesNoPlan() throws {
        // 250 m across: 2,500 cells a side at 10 cm.
        let wall = RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(125, floorY + 1.2, 0), dimensions: CodableVector3(x: 250, y: 2.4, z: 0))
        let floor = RoomSurface(kind: .floor, transform: try LiveTopsRoom.flat(125, floorY, 1.5), dimensions: CodableVector3(x: 250, y: 3, z: 0))
        let room = RoomGeometry(source: .fixture, surfaces: [wall, floor], objects: [], capturedAt: Date(timeIntervalSince1970: 0))
        XCTAssertNil(SensorSpotGuide(geometry: room, target: SIMD3(1, floorY + 0.8, 1)), "no floor plan: the guide leads in a straight line")
        let real = try LiveTopsRoom.room([])
        XCTAssertNotNil(SensorSpotGuide(geometry: real, target: SIMD3(1.5, floorY + 0.8, 1.5)), "a real room as before")
    }

    func testRoomsSavedWithEndlessSizesNeitherHangNorCrash() throws {
        for size: Float in [1e30, .infinity, .greatestFiniteMagnitude] {
            let table = RoomObject(category: "table", transform: try LiveTopsRoom.transform(1.5, floorY + 0.4, 1.5),
                                   dimensions: CodableVector3(x: size, y: 0.75, z: size))
            let wall = RoomSurface(kind: .wall, transform: try LiveTopsRoom.transform(1.5, floorY + 1.2, 0), dimensions: CodableVector3(x: size, y: 2.4, z: 0))
            let floor = RoomSurface(kind: .floor, transform: try LiveTopsRoom.flat(1.5, floorY, 1.5), dimensions: CodableVector3(x: size, y: size, z: 0))
            var room = try LiveTopsRoom.room([table])
            room.surfaces += [wall, floor]
            let started = Date()
            let spots = MonitorPlacementSpots.find(geometry: room, vents: [])
            XCTAssertTrue(spots.patches.allSatisfy { $0.objectID != table.id }, "no green on a top of \(size) m")
            _ = MonitorPlacementTarget.targets(of: spots)
            _ = SensorSpotGuide(geometry: room, target: SIMD3(1.5, floorY + 0.8, 1.5))
            XCTAssertLessThan(Date().timeIntervalSince(started), 30, "\(size) m: bounded")
        }
    }

    // MARK: - Fix round 3

    /// R1 and R2 (the review's probe H): a box drawn 20 cm longer than the real top, read up to 2 cm from its real end,
    /// and ARKit's one anchor wobbling its end between 1 cm past the real end and 3 cm short of it, ten times a second.
    /// The green doesn't change with the wobble.
    func testAPlaneEndWobblingAcrossAReadingDoesNotSwitchTheCut() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.8, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let realEnd: Float = 2.3
        func cast(_ ray: MonitorSpotLiveTops.ProbeRay) -> MonitorSpotLiveTops.Hit? {
            let p: SIMD3<Float>
            switch ray {
            case .fromTheCamera(let point): p = point
            case .straightDown(let origin): p = origin
            }
            if p.x <= realEnd { return MonitorSpotLiveTops.Hit(position: SIMD3(p.x, y, p.z), normal: LiveTopsRoom.up) }
            guard case .fromTheCamera = ray else { return nil }
            return MonitorSpotLiveTops.Hit(position: SIMD3(p.x + 1.0, floorY, p.z), normal: LiveTopsRoom.up)
        }
        var now: TimeInterval = 0
        while now < 4 {
            if let probe = live.nextProbe(at: now, from: SIMD3(1.5, y + 0.6, 0.9), inView: { _ in true }) {
                live.probed(probe, hit: live.reading(for: probe, inView: { _ in true }, cast: cast), inView: true, at: now)
            }
            now += 0.1
        }
        for (i, x) in [Float(0.7), 1.5, 2.28].enumerated() {
            live.read(SIMD3(x, y, 1.5), normal: LiveTopsRoom.up, from: .probe, at: 5 + Double(i) * 0.1)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found: \(live.state(of: table.id))") }
        let anchor = UUID()
        func plane(end: Float) -> LevelPlane {
            LevelPlane(center: SIMD3((0.5 + end) / 2, y, 1.5), alongX: SIMD3(1, 0, 0), width: end - 0.5, depth: 0.8, kind: "table", anchorID: anchor)
        }
        var redraws = 0
        var farEdges: Set<Float> = []
        for step in 0..<10 {
            if live.planesSeen([plane(end: step % 2 == 0 ? realEnd + 0.01 : realEnd - 0.03)], at: 6 + Double(step) * 0.1) { redraws += 1 }
            farEdges.insert(live.shown(spots).patches.flatMap(\.points).map(\.x).max() ?? 0)
        }
        XCTAssertLessThanOrEqual(redraws, 1, "a 4 cm wobble of the plane's end doesn't redraw the green every time")
        XCTAssertEqual(farEdges.count, 1, "the green's end stays where it is: \(farEdges)")
        XCTAssertLessThan(farEdges.first ?? 9, realEnd, "and on the real top")
    }

    /// R4 (the review's probe I): the spot was moved off a cut; then the green changes so the sensor no longer fits
    /// where the spot stands but fits at the scan's spot. One move, straight back there.
    func testWhenTheSpotMustMoveAnywayAndTheScansSpotFitsItGoesThereAtOnce() throws {
        let counter = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.6, height: 0.9)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([counter]), vents: [])
        let planned = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        func kept(centerDX: Float, half: Float) throws -> MonitorPlacementSpots {
            var patches = spots.patches
            let inset = MonitorPlacementPatch.Inset(transform: try LiveTopsRoom.transform(planned.position.x + centerDX, planned.position.y, 1.5),
                                                    halfSize: SIMD2(half, 0.25))
            patches[0] = patches[0].cut(at: inset)
            patches[0].points = patches[0].points.filter { point in patches[0].rectangles.contains { $0.contains(point) } }
            return MonitorPlacementSpots(patches: patches, fallback: nil)
        }
        var targeting = CO2GuideTargeting(targets: [planned])
        var moves: [Float] = []
        if let p = targeting.followTheFooting(in: try kept(centerDX: 0.55, half: 0.5), now: 0) { moves.append(p.x) }
        let second = try kept(centerDX: -0.3, half: 0.4)
        var now: TimeInterval = 0.1
        while now < 2 {
            if let p = targeting.followTheFooting(in: second, now: now) { moves.append(p.x) }
            now += 1.0 / 15
        }
        XCTAssertEqual(moves.count, 2, "off the cut, then straight back to the scan's spot: \(moves)")
        XCTAssertEqual(moves.last ?? 0, planned.position.x, accuracy: 1e-5)
    }

    /// R3: a refused spot's green is hidden only once it has been refused for `RefusedGreenHold.hideAfterSeconds`, and
    /// shown again at once.
    func testARefusedSpotsGreenHidesAfterASecondAndShowsAtOnce() {
        var hold = RefusedGreenHold()
        XCTAssertEqual(hold.hidden(refused: [0], now: 0), [])
        XCTAssertEqual(hold.hidden(refused: [], now: 0.3), [], "a moment's refusal never hides it")
        XCTAssertEqual(hold.hidden(refused: [0], now: 0.4), [])
        XCTAssertEqual(hold.hidden(refused: [0, 1], now: 1.0), [], "the clock started again at 0.4")
        XCTAssertEqual(hold.hidden(refused: [0, 1], now: 1.4), [0])
        XCTAssertEqual(hold.hidden(refused: [0, 1], now: 2.0), [0, 1])
        XCTAssertEqual(hold.hidden(refused: [1], now: 2.1), [1], "shown again at once")
    }

    /// R5: a held rectangle whose anchor ARKit no longer has goes; a frame with no planes at all keeps them.
    func testAHeldPlaneWhoseAnchorIsGoneIsDropped() throws {
        let (table, geometry, spots) = try longTable()
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        let surface = LiveTopsRoom.Surface(y: y, x: 0.5...2.0, z: 1.1...1.9)
        for step in 0..<40 {
            LiveTopsRoom.look(&live, from: SIMD3(1.5, y + 0.6, 0.8), at: [surface], start: Double(step) * 0.1, seconds: 0.1, castsStraightDown: false)
        }
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        func plane(fromX: Float, toX: Float) -> LevelPlane {
            LevelPlane(center: SIMD3((fromX + toX) / 2, y, 1.5), alongX: SIMD3(1, 0, 0), width: toX - fromX, depth: 0.8, kind: "table", anchorID: UUID())
        }
        // ARKit merges two planes: the one spreading past the real end (x 2.0) goes, a new one over the real top stays.
        let spreading = plane(fromX: 1.4, toX: 2.5)
        let real = plane(fromX: 0.5, toX: 1.98)
        live.planesSeen([spreading, real], at: 0)
        XCTAssertEqual(live.partsOffItsPlanes(of: table.id), 0)
        live.planesSeen([], at: 1)
        XCTAssertEqual(live.partsOffItsPlanes(of: table.id), 0, "a frame with no planes keeps them")
        live.planesSeen([real], at: 2)
        XCTAssertEqual(live.partsOffItsPlanes(of: table.id), 0, "gone for a moment only: kept")
        live.planesSeen([real], at: 2 + MonitorSpotLiveTops.planeHoldSeconds)
        XCTAssertGreaterThan(live.partsOffItsPlanes(of: table.id), 0, "the merged anchor's rectangle went with it")
    }

    // MARK: - Follow-up N1

    /// A box drawn longer than the real top (real end at `realEnd`), found from the front: the looks read the real top
    /// and past its end meet the floor beyond (as on the Tester shelf).
    private func foundTable(realEnd: Float) throws -> (RoomObject, MonitorPlacementSpots, MonitorSpotLiveTops, Float) {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.0, depth: 0.8, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let y = floorY + 0.75
        func cast(_ ray: MonitorSpotLiveTops.ProbeRay) -> MonitorSpotLiveTops.Hit? {
            guard case .fromTheCamera(let p) = ray else { return nil }
            if p.x <= realEnd { return MonitorSpotLiveTops.Hit(position: SIMD3(p.x, y, p.z), normal: LiveTopsRoom.up) }
            return MonitorSpotLiveTops.Hit(position: SIMD3(p.x + 0.5, floorY, p.z), normal: LiveTopsRoom.up)
        }
        var now: TimeInterval = 0
        while now < 4 {
            if let probe = live.nextProbe(at: now, from: SIMD3(1.5, y + 0.6, 0.9), inView: { _ in true }) {
                live.probed(probe, hit: live.reading(for: probe, inView: { _ in true }, cast: cast), inView: true, at: now)
            }
            now += 0.1
        }
        for (i, x) in [Float(0.7), 1.3, realEnd - 0.02].enumerated() {
            live.read(SIMD3(x, y, 1.5), normal: LiveTopsRoom.up, from: .probe, at: 5 + Double(i) * 0.1)
        }
        return (table, spots, live, y)
    }

    /// N1 (review 4's check J): ARKit's anchor still growing when the top is found, 5 cm every 0.25 s up to the real
    /// end. Growth over where the top was read lands at once, so the green keeps in from the real end within a second
    /// of the plane reaching it (it was 2 s after the plane settled).
    func testAPlaneStillGrowingOverTheReadingsCutsAsSoonAsItReachesTheRealEnd() throws {
        let realEnd: Float = 2.0
        var (table, spots, live, y) = try foundTable(realEnd: realEnd)
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        let anchor = UUID()
        func plane(end: Float) -> LevelPlane {
            LevelPlane(center: SIMD3((0.5 + end) / 2, y, 1.5), alongX: SIMD3(1, 0, 0), width: end - 0.5, depth: 0.8, kind: "table", anchorID: anchor)
        }
        var t: TimeInterval = 10
        var end: Float = 1.0
        var reachedAt: TimeInterval?
        var cutAt: TimeInterval?
        while t < 18 {
            live.planesSeen([plane(end: end)], at: t)
            let far = live.shown(spots).patches.flatMap(\.points).map(\.x).max() ?? 0
            if end >= realEnd - 1e-4, reachedAt == nil { reachedAt = t }
            if cutAt == nil, reachedAt != nil, far <= realEnd - 0.05 + 1e-3 { cutAt = t }
            end = min(end + 0.05, realEnd)
            t += 0.25
        }
        let reached = try XCTUnwrap(reachedAt)
        let cut = try XCTUnwrap(cutAt, "the green keeps in from the real end")
        XCTAssertLessThanOrEqual(cut - reached, 1.0, "within a second of the plane reaching its size")
    }

    /// N1 (review 4's check H2): growth past where the top was read still waits: the anchor's end wobbling 4 cm across
    /// the last reading every half second never redraws.
    func testAPlaneEndWobblingPastTheReadingsWithTheLooksTimesDoesNotRedraw() throws {
        let realEnd: Float = 2.3
        var (table, _, live, y) = try foundTable(realEnd: realEnd)
        guard case .found = live.state(of: table.id) else { return XCTFail("found") }
        let anchor = UUID()
        func plane(end: Float) -> LevelPlane {
            LevelPlane(center: SIMD3((0.5 + end) / 2, y, 1.5), alongX: SIMD3(1, 0, 0), width: end - 0.5, depth: 0.8, kind: "table", anchorID: anchor)
        }
        var t: TimeInterval = 10
        live.planesSeen([plane(end: realEnd + 0.01)], at: t)
        var redraws = 0
        for step in 0..<20 {
            t += 0.5
            if live.planesSeen([plane(end: step % 2 == 0 ? realEnd - 0.03 : realEnd + 0.01)], at: t) { redraws += 1 }
        }
        XCTAssertEqual(redraws, 0)
        // A plane spreading 10 cm past every reading waits the hold, then lands.
        XCTAssertFalse(live.planesSeen([plane(end: realEnd + 0.12)], at: t + 0.5))
        XCTAssertFalse(live.planesSeen([plane(end: realEnd + 0.12)], at: t + 0.5 + MonitorSpotLiveTops.planeHoldSeconds / 2), "still waiting")
        XCTAssertTrue(live.planesSeen([plane(end: realEnd + 0.12)], at: t + 0.5 + MonitorSpotLiveTops.planeHoldSeconds), "lands after the hold")
    }
}
