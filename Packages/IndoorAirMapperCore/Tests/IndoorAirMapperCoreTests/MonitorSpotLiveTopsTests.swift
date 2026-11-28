import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 108 (build 98, the owner: "the green box was way above the table"): the CO2 sensor's green lies on the real
/// top the LiDAR measures, not on RoomPlan's box. A made-up bathroom shaped like the owner's, with made-up numbers: the
/// floor 1.25 m under the origin, a vanity box 0.78 m tall with a sink set into its left half whose real counter reads
/// 9 cm higher than the box, a tall cabinet 2.35 m high, a toilet 0.9 m high and a bathtub.
final class MonitorSpotLiveTopsTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let floorY: Float = -1.25
    private let up = SIMD3<Float>(0, 1, 0)

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// Walls 2.4 m high around a 3 m by 3 m floor (x 0 to 3, z 0 to 3).
    private func walls() throws -> [RoomSurface] {
        let middle = floorY + 1.2
        return [
            RoomSurface(kind: .wall, transform: try transform(1.5, middle, 0), dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(1.5, middle, 3), dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, middle, 1.5).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(3, middle, 1.5).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 3, y: 2.4, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(1.5, floorY, 1.5), dimensions: CodableVector3(x: 3, y: 3, z: 0)),
        ]
    }

    /// A box standing on the floor, `height` tall, its middle at (x, z).
    private func standing(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, floorY + height / 2, z),
                   dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    private struct Bathroom {
        var geometry: RoomGeometry
        var vanity: RoomObject
        var sink: RoomObject
        var tallCabinet: RoomObject
        /// The vanity's box top, in the scan's numbers.
        var boxTopY: Float
    }

    private func bathroom(extra: [RoomObject] = []) throws -> Bathroom {
        // x 1.05 to 1.95, z 0.25 to 0.8: against the near wall, in the middle.
        let vanity = try standing("storage", x: 1.5, z: 0.525, width: 0.9, depth: 0.55, height: 0.78)
        // Set into the vanity's left half, flush with its box top.
        let sink = RoomObject(category: "sink", transform: try transform(1.27, floorY + 0.78 - 0.1, 0.52),
                              dimensions: CodableVector3(x: 0.42, y: 0.2, z: 0.38))
        let tallCabinet = try standing("storage", x: 0.4, z: 0.4, width: 0.6, depth: 0.5, height: 2.35)
        let toilet = try standing("toilet", x: 2.6, z: 1.5, width: 0.4, depth: 0.7, height: 0.9)
        let bathtub = try standing("bathtub", x: 1.5, z: 2.6, width: 1.5, depth: 0.75, height: 0.55)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(),
                                    objects: [bathtub, sink, tallCabinet, toilet, vanity] + extra, capturedAt: date)
        return Bathroom(geometry: geometry, vanity: vanity, sink: sink, tallCabinet: tallCabinet, boxTopY: floorY + 0.78)
    }

    // MARK: - Which tops get green

    func testOnlyTheVanityGetsGreenNeverTheTallCabinetTheToiletOrTheTub() throws {
        let room = try bathroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        XCTAssertFalse(spots.patches.isEmpty)
        XCTAssertTrue(spots.patches.allSatisfy { $0.objectID == room.vanity.id })
        XCTAssertEqual(spots.patches[0].topY, room.boxTopY, accuracy: 1e-4)
        let live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        XCTAssertEqual(live.objectIDs, [room.vanity.id])
    }

    // MARK: - Nothing before the live top

    func testNothingIsDrawnAndNothingGetsACheckMarkBeforeTheRealCounterIsSeen() throws {
        let room = try bathroom()
        let zones = MonitorPlacementZones(geometry: room.geometry, vents: [])
        let live = MonitorSpotLiveTops(spots: zones.spots, geometry: room.geometry)
        let shown = live.shown(zones.spots)
        XCTAssertEqual(live.state(of: room.vanity.id), .looking)
        XCTAssertTrue(shown.drawings.isEmpty)
        XCTAssertTrue(shown.outlineDrawings.isEmpty)
        XCTAssertFalse(shown.isDrawn)
        XCTAssertTrue(shown.hasGreen)
        // The patch keeps its place in the list (the guide's targets count on it), with nothing to draw.
        XCTAssertEqual(shown.patches.count, zones.spots.patches.count)
        let counter = zones.spots.patches[0].points[0]
        XCTAssertEqual(zones.aim(at: counter)?.look, .good, "the scan's own zones judge the box top")
        XCTAssertNil(zones.showing(shown).aim(at: counter + SIMD3(0, 0.09, 0)), "no check mark before the green shows")
    }

    // MARK: - On the real counter

    func testTheGreenLiesOnTheRealCounterNineCentimetresAboveTheBox() throws {
        let room = try bathroom()
        let zones = MonitorPlacementZones(geometry: room.geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: zones.spots, geometry: room.geometry)
        let points = zones.spots.patches[0].points
        let spread = MonitorSpotLiveTops.spread(points, count: 3)
        let realY = room.boxTopY + 0.09
        XCTAssertFalse(live.read(SIMD3(spread[0].x, realY, spread[0].z), normal: up), "one place is not enough")
        XCTAssertFalse(live.read(SIMD3(spread[1].x, realY + 0.004, spread[1].z), normal: up), "review M1: nor two")
        XCTAssertEqual(live.state(of: room.vanity.id), .looking)
        XCTAssertTrue(live.read(SIMD3(spread[2].x, realY + 0.002, spread[2].z), normal: up))
        guard case .found(let y) = live.state(of: room.vanity.id) else { return XCTFail("the counter is found") }
        XCTAssertEqual(y, realY + 0.002, accuracy: 1e-4)

        let shown = live.shown(zones.spots)
        XCTAssertEqual(shown.patches[0].topY, y, accuracy: 1e-4)
        let drawn = shown.drawings.flatMap(\.positions)
        XCTAssertFalse(drawn.isEmpty)
        for position in drawn {
            XCTAssertEqual(position.y, y + MonitorPlacementSpots.drawingLiftMeters, accuracy: 1e-4, "2 cm over the real counter")
        }
        XCTAssertTrue(shown.outlineDrawings.flatMap(\.positions).allSatisfy { abs($0.y - y) < 0.03 })
        // The aim on the real counter gets the check mark; the green and the aim agree.
        let aimed = SIMD3(points[0].x, realY, points[0].z)
        XCTAssertEqual(zones.showing(shown).aim(at: aimed)?.look, .good)
        // Nothing moved sideways.
        XCTAssertEqual(shown.patches[0].points.map { SIMD2($0.x, $0.z) }, points.map { SIMD2($0.x, $0.z) })
    }

    func testABookOnTheCounterDoesNotSetItsHeight() throws {
        let room = try bathroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        let points = MonitorSpotLiveTops.spread(spots.patches[0].points, count: 4)
        let realY = room.boxTopY + 0.09
        var live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        // The book and the counter at one place each: they don't agree, so nothing is found.
        live.read(SIMD3(points[0].x, realY + 0.04, points[0].z), normal: up)
        live.read(SIMD3(points[1].x, realY, points[1].z), normal: up)
        XCTAssertEqual(live.state(of: room.vanity.id), .looking)
        // Two more places on the counter: the counter wins.
        live.read(SIMD3(points[2].x, realY, points[2].z), normal: up)
        live.read(SIMD3(points[3].x, realY + 0.003, points[3].z), normal: up)
        guard case .found(let y) = live.state(of: room.vanity.id) else { return XCTFail("the counter is found") }
        XCTAssertEqual(y, realY, accuracy: 0.004)
    }

    func testTheSameSpotReadAgainAndAgainIsOnePlace() throws {
        let room = try bathroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        let point = spots.patches[0].points[0]
        var live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        for _ in 0..<10 { live.read(SIMD3(point.x, room.boxTopY + 0.09, point.z), normal: up) }
        XCTAssertEqual(live.state(of: room.vanity.id), .looking, "the aim resting on one spot is one place")
    }

    func testWhatIsNotTheTopIsLeftOut() throws {
        let room = try bathroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        let point = spots.patches[0].points[0]
        var live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        // The floor under a vanity that isn't there any more: far below its box, so not its top.
        XCTAssertFalse(live.read(SIMD3(point.x, floorY, point.z), normal: up))
        XCTAssertFalse(live.read(SIMD3(point.x + 0.1, floorY, point.z), normal: up))
        // A wall cabinet's front: not level.
        XCTAssertFalse(live.read(SIMD3(point.x, room.boxTopY, point.z), normal: SIMD3(0, 0, 1)))
        // Level and at the right height, but beside the vanity.
        XCTAssertFalse(live.read(SIMD3(2.3, room.boxTopY, 1.2), normal: up))
        XCTAssertFalse(live.read(SIMD3(2.4, room.boxTopY, 1.2), normal: up))
        XCTAssertEqual(live.state(of: room.vanity.id), .looking)
        XCTAssertTrue(live.shown(spots).drawings.isEmpty, "a top whose live surface can't be found isn't drawn")
    }

    func testTheGreenMovesOnlyByACentimetreOrMore() throws {
        let room = try bathroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        let points = MonitorSpotLiveTops.spread(spots.patches[0].points, count: 4)
        var live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        let realY = room.boxTopY + 0.09
        live.read(SIMD3(points[0].x, realY, points[0].z), normal: up)
        live.read(SIMD3(points[1].x, realY, points[1].z), normal: up)
        live.read(SIMD3(points[2].x, realY, points[2].z), normal: up)
        XCTAssertEqual(live.state(of: room.vanity.id), .found(y: realY))
        live.read(SIMD3(points[3].x, realY + 0.006, points[3].z), normal: up)
        XCTAssertFalse(live.read(SIMD3(points[0].x, realY + 0.006, points[0].z), normal: up), "6 mm: drawn where it was")
        XCTAssertEqual(live.state(of: room.vanity.id), .found(y: realY))
    }

    // MARK: - Too low, too high

    func testARealTopTooHighOrTooLowForASensorIsNeverDrawn() throws {
        // A shelf whose box says 1.2 m (green from the scan) but the real top reads 1.35 m (task 122: the highest top
        // is 1.25 m, was 1.5 m with a 1.45 m box reading 1.6 m); a low table whose box says 0.52 m but reads 0.44 m.
        // Task 132, review 3: a toilet is a seat for the sensor, so both stand more than a metre from it.
        let shelf = try standing("shelf", x: 0.4, z: 1.3, width: 0.6, depth: 0.4, height: 1.2)
        let low = try standing("table", x: 0.4, z: 1.95, width: 0.6, depth: 0.5, height: 0.52)
        let room = try bathroom(extra: [shelf, low])
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        XCTAssertTrue(spots.patches.contains { $0.objectID == shelf.id }, "the scan's box says green")
        XCTAssertTrue(spots.patches.contains { $0.objectID == low.id }, "the scan's box says green")
        var live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        func readThrice(_ object: RoomObject, at y: Float) {
            let points = MonitorSpotLiveTops.spread(spots.patches.filter { $0.objectID == object.id }.flatMap(\.points), count: 3)
            for point in points { live.read(SIMD3(point.x, y, point.z), normal: up) }
        }
        readThrice(shelf, at: floorY + 1.35)
        readThrice(low, at: floorY + 0.44)
        XCTAssertEqual(live.state(of: shelf.id), .tooHigh(y: floorY + 1.35))
        XCTAssertEqual(live.state(of: low.id), .tooLow(y: floorY + 0.44))
        XCTAssertTrue(live.state(of: shelf.id).isRefused)
        let shown = live.shown(spots)
        XCTAssertFalse(shown.drawings.contains { $0.objectID == shelf.id || $0.objectID == low.id })
    }

    // MARK: - Looks

    func testProbesLookOverTheGreenAtMostTenTimesASecond() throws {
        let room = try bathroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: room.geometry)
        guard let first = live.nextProbe(at: 10) else { return XCTFail("a top to look for") }
        XCTAssertEqual(first.objectID, room.vanity.id)
        XCTAssertEqual(first.downOrigin.y, room.boxTopY + MonitorSpotLiveTops.searchMeters + 0.05, accuracy: 1e-4)
        XCTAssertEqual(SIMD2(first.downOrigin.x, first.downOrigin.z), SIMD2(first.point.x, first.point.z))
        XCTAssertTrue(spots.patches[0].points.contains(first.point))
        XCTAssertNil(live.nextProbe(at: 10.05))
        guard let second = live.nextProbe(at: 10.1) else { return XCTFail("the next look") }
        XCTAssertNotEqual(second.point, first.point, "the looks go round the green")
        // Review S5: once found, a top is looked at until each of its points was read twice, then no more
        // (`MonitorSpotLiveTopsReviewTests`).
        XCTAssertFalse(live.isSettled)
    }

    func testTheMarkedSpotOnTheFloorStaysWhereItIs() throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertNil(spots.fallback?.objectID)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertNil(live.nextProbe(at: 0))
        XCTAssertEqual(live.shown(spots), spots)
    }

    // MARK: - The guide

    func testTheGuideLeavesASpotWhoseTopIsRefused() throws {
        // Task 122: 1.2 m, under the highest top (1.25 m, was 1.5 m with a 1.45 m shelf). Task 132, review 3: more than a
        // metre from the toilet, a seat for the sensor.
        let shelf = try standing("shelf", x: 0.4, z: 1.3, width: 0.6, depth: 0.4, height: 1.2)
        let room = try bathroom(extra: [shelf])
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: [])
        let targets = MonitorPlacementTarget.targets(of: spots)
        XCTAssertGreaterThanOrEqual(targets.count, 2)
        var targeting = CO2GuideTargeting(targets: targets)
        guard let first = targeting.target?.objectID else { return XCTFail("a target") }
        XCTAssertNil(targeting.leaveARefusedSpot({ _ in false }, person: nil, now: 0))
        XCTAssertEqual(targeting.leaveARefusedSpot({ $0.objectID == first }, person: nil, now: 1), .liveTopRefused)
        XCTAssertNotEqual(targeting.target?.objectID, first)
        // Review S2: nowhere better to go, so the guide leads nowhere rather than to a refused top.
        XCTAssertEqual(targeting.leaveARefusedSpot({ _ in true }, person: nil, now: 2), .everyLiveTopRefused)
        XCTAssertNil(targeting.target)
    }
}
