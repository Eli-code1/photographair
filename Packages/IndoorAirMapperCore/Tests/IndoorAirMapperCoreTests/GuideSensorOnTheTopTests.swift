import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 116 (the owner, build 99: "I do really like the little animated [sensor] also, but I do feel like there's
/// like a green circle in the thing. I don't understand what that is. And then in like under the circle, it's like
/// transparent"; and no green spot hanging off the table). The ring goes while the see-through sensor shows, the
/// sensor reads as a real one (a mostly solid body, an opaque screen), and the green and the sensor at any point of it
/// lie fully on the real top, never over its edge. Made-up rooms, none of the owner's.
final class GuideSensorOnTheTopTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    // MARK: - The ring and the sensor

    func testTheRingNeverShowsWithTheSensor() {
        XCTAssertFalse(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: 0, isPlaced: false), "one thing at the spot, not a circle round a box")
        XCTAssertFalse(GuideRing.isShown(stage: .onGreen, ghostDistanceFromSpotMeters: 0.1, isPlaced: false))
        XCTAssertTrue(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: nil, isPlaced: false), "only while no sensor stands there")
        XCTAssertFalse(GuideRing.isShown(stage: .far, ghostDistanceFromSpotMeters: nil, isPlaced: false), "far away the pin shows the spot")
        XCTAssertFalse(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: nil, isPlaced: true))
    }

    func testTheSensorIsMostlySolidWithAnOpaqueScreen() {
        XCTAssertGreaterThanOrEqual(SensorGhost.bodyOpacity(reduceTransparency: false), 0.85, "not a vague see-through box")
        XCTAssertLessThan(SensorGhost.bodyOpacity(reduceTransparency: false), 1, "still a sensor to be, not the real one")
        XCTAssertEqual(SensorGhost.bodyOpacity(reduceTransparency: true), 1, "Reduce Transparency: fully solid")
        XCTAssertEqual(SensorGhost.screenOpacity, 1)
        // Task 119: the white box with a light e-ink screen (was a dark screen face).
        XCTAssertGreaterThan(SensorGhost.screenBrightness, 0.7, "a light screen face")
        XCTAssertGreaterThan(SensorGhost.screenInsetMeters, 0)
        XCTAssertLessThan(SensorGhost.screenInsetMeters, CO2GuideConstants.sensorWidthMeters / 4)
    }

    // MARK: - The green stays in from the top's edge

    private func room(_ objects: [RoomObject]) throws -> RoomGeometry { try LiveTopsRoom.room(objects) }

    /// Seen from above, how far `point` lies inside the box's footprint (negative outside).
    private func inside(_ point: SIMD3<Float>, of object: RoomObject) -> Float {
        let local = object.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let half = simd_abs(object.dimensions.simd) / 2
        return min(half.x - abs(local.x), half.z - abs(local.z))
    }

    func testTheGreenStopsWhereTheWholeSensorStillLiesOnTheTop() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try room([table]), vents: [])
        let patch = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        let half = CO2GuideConstants.sensorWidthMeters / 2
        for point in patch.points {
            // Any point of the green may be where the see-through sensor stands.
            for corner in SensorGhost.corners(at: point, alongX: SIMD3(1, 0, 0)) {
                XCTAssertGreaterThanOrEqual(inside(corner, of: table), CO2GuideConstants.footprintMarginMeters - 1e-4,
                                            "the sensor at \(point) hangs over the table's edge")
            }
        }
        for rectangle in patch.rectangles {
            let matrix = rectangle.transform.simdMatrix
            for (a, b) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(Float, Float)] {
                let corner = matrix * SIMD4<Float>(a * rectangle.width / 2, 0, b * rectangle.depth / 2, 1)
                XCTAssertGreaterThanOrEqual(inside(SIMD3(corner.x, corner.y, corner.z), of: table), MonitorPlacementSpots.edgeMarginMeters - 1e-4)
            }
        }
        XCTAssertGreaterThanOrEqual(MonitorPlacementSpots.edgeMarginMeters, half + CO2GuideConstants.footprintMarginMeters - 1e-5)
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        XCTAssertGreaterThanOrEqual(inside(target.position, of: table), half + MonitorPlacementSpots.edgeMarginMeters, "the spot well in")
    }

    func testTheMarkedSquareStaysInFromTheTopsEdgeToo() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let grid = try XCTUnwrap(TopGrid(table))
        let corner = grid.point(column: 0, row: 0)
        let square = try XCTUnwrap(grid.square(around: corner))
        let matrix = square.transform.simdMatrix
        for (a, b) in [(-1, -1), (-1, 1), (1, -1), (1, 1)] as [(Float, Float)] {
            let point = matrix * SIMD4<Float>(a * square.width / 2, 0, b * square.depth / 2, 1)
            XCTAssertGreaterThanOrEqual(inside(SIMD3(point.x, point.y, point.z), of: table), MonitorPlacementSpots.edgeMarginMeters - 1e-4)
        }
    }

    // MARK: - On the real top, read live

    /// A desk whose scan box reaches 20 cm past its real back edge (a cable tray, a wall behind it).
    func testOnADeskWhoseBoxReachesPastItsBackEdgeNoSensorAtAnyGreenPointHangsOverTheRealEdge() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.8, height: 0.85)
        let geometry = try room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let desk = LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.1...1.7)
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: [desk], start: 0, seconds: 15)
        let shown = live.shown(spots)
        let drawn = shown.patches.flatMap(\.points)
        XCTAssertFalse(drawn.isEmpty)
        for point in drawn {
            for corner in SensorGhost.corners(at: point, alongX: SIMD3(1, 0, 0)) {
                XCTAssertTrue(desk.holds(corner.x, corner.z), "the sensor at \(point) would hang over the desk's real back edge")
            }
        }
        // The spot the guide leads to sits with the whole sensor on drawn green, so on the real desk.
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let footing = try XCTUnwrap(MonitorPlacementTarget.footing(of: target, in: shown))
        for corner in SensorGhost.corners(at: footing, alongX: target.alongX) {
            XCTAssertTrue(desk.holds(corner.x, corner.z), "the spot's sensor would hang over the edge")
        }
        XCTAssertEqual(footing.y, deskY, accuracy: 0.03, "on the desk's own height")
        // A spot over the floor past the edge: the sensor goes in onto the desk, so the guide still leads there.
        var past = target
        past.position = SIMD3(1.5, past.position.y, 1.8)
        let moved = try XCTUnwrap(MonitorPlacementTarget.footing(of: past, in: shown))
        XCTAssertTrue(desk.holds(moved.x, moved.z + CO2GuideConstants.sensorWidthMeters / 2))
        XCTAssertFalse(live.refuses(past, shown: shown))
    }

    func testAFootingIsTheSpotItselfWhenTheWholeSensorFitsThere() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try room([table]), vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let footing = try XCTUnwrap(MonitorPlacementTarget.footing(of: target, in: spots))
        XCTAssertEqual(SIMD2(footing.x, footing.z), SIMD2(target.position.x, target.position.z))
        // Nothing drawn under it yet (the live top isn't found): no footing to stand on.
        var empty = spots.patches
        for index in empty.indices { empty[index].rectangles = [] }
        XCTAssertNil(MonitorPlacementTarget.footing(of: target, in: MonitorPlacementSpots(patches: empty, fallback: nil)))
    }
}
