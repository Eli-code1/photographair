import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, S-new-4: on a small green whose box lies a few cm under the real top, the camera's ray
/// meets the real top before the green and lands off it. The look then tries the ray to the green lifted to the
/// height it met and the ray straight down, so a narrow patch still finds its top; and a green is never drawn hidden
/// under a top the looks have seen over it.
final class LiveTopsSmallGreenTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    func testANarrowSpotNineCentimetresUnderTheCounterFindsTheCounterAtFortyFiveDegrees() throws {
        // A narrow top 8 cm deep: no patch fits, so one 20 cm spot on it is marked. The real counter is 9 cm higher.
        let shelf = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.3, width: 1, depth: 0.08, height: 0.9)
        let geometry = try LiveTopsRoom.room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.fallback?.objectID, shelf.id)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let boxY = floorY + 0.9
        let counterY = boxY + 0.09
        // The camera 1 m back and 1 m above the box top: every ray comes down at 45 degrees.
        let camera = SIMD3<Float>(1.5, boxY + 1.0, 1.3)
        LiveTopsRoom.look(&live, from: camera, at: [LiveTopsRoom.Surface(y: counterY, x: 1.0...2.0, z: 0.2...0.4)], start: 0, seconds: 10)
        guard case .found(let y) = live.state(of: shelf.id) else { return XCTFail("found on the counter, not drawn on the box under it") }
        XCTAssertEqual(y, counterY, accuracy: 1e-4)
    }

    func testAGreenIsNeverDrawnOnItsBoxUnderARealTopItsLooksHaveSeen() throws {
        let shelf = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.3, width: 1, depth: 0.08, height: 0.9)
        let geometry = try LiveTopsRoom.room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let marked = try XCTUnwrap(spots.fallback)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let boxY = floorY + 0.9
        let counterY = boxY + 0.09
        // Third round m-1: only two bits of the real top read, at two opposite corners of the marked spot (about 16 cm
        // apart), so they never agree at three places but do agree at two far enough apart.
        let grid = MonitorSpotLiveTops.grid(on: marked.rectangle)
        let corners = [grid[0], grid[8]]
        XCTAssertGreaterThanOrEqual(simd_distance(SIMD2(corners[0].x, corners[0].z), SIMD2(corners[1].x, corners[1].z)),
                                    MonitorSpotLiveTops.apartMeters)
        let camera = SIMD3<Float>(marked.position.x, boxY + 0.8, 1.0)
        let bits = corners.map { LiveTopsRoom.Surface(y: counterY, x: ($0.x - 0.02)...($0.x + 0.02), z: ($0.z - 0.02)...($0.z + 0.02)) }
        LiveTopsRoom.look(&live, from: camera, at: bits, start: 0, seconds: 10)
        guard case .onTheBox(let y) = live.state(of: shelf.id) else { return XCTFail("falls back after 8 s close by") }
        XCTAssertEqual(y, counterY, accuracy: 0.004, "on the real top it saw, not 9 cm under it")
    }

    func testOneThingReadOverTheGreenDoesNotLiftTheFallback() throws {
        // Third round m-1: a 4 cm stack of magazines, 12 cm across, on a glass top reads at one place only; the green
        // stays on the box.
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let box = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }).topY
        let middle = MonitorSpotLiveTops.spread(spots.patches.filter { $0.objectID == table.id }.flatMap(\.points), count: 1)[0]
        let magazines = LiveTopsRoom.Surface(y: box + 0.04, x: (middle.x - 0.06)...(middle.x + 0.06), z: (middle.z - 0.06)...(middle.z + 0.06))
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.4, 0.6), at: [magazines], start: 0, seconds: 10)
        XCTAssertEqual(live.state(of: table.id), .onTheBox(y: box), "one place can't set a height")
    }

    func testTheLiftedRayAloneFindsTheCounterOverANarrowSpot() throws {
        // Third round m-6: with every ray straight down meeting nothing, only the camera's ray to the green lifted to
        // the height the first one met can read the counter.
        let shelf = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.3, width: 1, depth: 0.08, height: 0.9)
        let geometry = try LiveTopsRoom.room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let boxY = floorY + 0.9
        let counterY = boxY + 0.09
        let camera = SIMD3<Float>(1.5, boxY + 1.0, 1.3)
        LiveTopsRoom.look(&live, from: camera, at: [LiveTopsRoom.Surface(y: counterY, x: 1.0...2.0, z: 0.2...0.4)], start: 0, seconds: 10,
                          castsStraightDown: false)
        guard case .found(let y) = live.state(of: shelf.id) else { return XCTFail("found by the lifted ray") }
        XCTAssertEqual(y, counterY, accuracy: 1e-4)
    }

    func testTheFallbackIsLiftedWhenTheSecondPlaceIsReadAfterTheEightSeconds() throws {
        // Fourth round m-D: the narrow counter reads at one corner of the marked spot at first, the other later.
        let shelf = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.3, width: 1, depth: 0.08, height: 0.9)
        let geometry = try LiveTopsRoom.room([shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let marked = try XCTUnwrap(spots.fallback)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let boxY = floorY + 0.9
        let counterY = boxY + 0.09
        let grid = MonitorSpotLiveTops.grid(on: marked.rectangle)
        let bits = [grid[0], grid[8]].map { LiveTopsRoom.Surface(y: counterY, x: ($0.x - 0.02)...($0.x + 0.02), z: ($0.z - 0.02)...($0.z + 0.02)) }
        let camera = SIMD3<Float>(marked.position.x, boxY + 0.8, 1.0)
        LiveTopsRoom.look(&live, from: camera, at: [bits[0]], start: 0, seconds: 9)
        guard case .onTheBox(let first) = live.state(of: shelf.id) else { return XCTFail("on its box after 8 s") }
        XCTAssertEqual(first, boxY, accuracy: 0.004, "one place read so far")
        LiveTopsRoom.look(&live, from: camera, at: bits, start: 9, seconds: 12)
        XCTAssertEqual(live.state(of: shelf.id).drawnY ?? 0, counterY, accuracy: 0.004, "lifted once the second place reads")
    }
}
