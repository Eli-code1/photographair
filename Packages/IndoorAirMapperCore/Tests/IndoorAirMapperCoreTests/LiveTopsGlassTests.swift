import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-3: a glass table over a shelf. The LiDAR reads through the glass, so the only
/// level it finds is the shelf under it and most looks meet nothing. The green stays on the table's box then. A box
/// drawn too tall over a real desk that reads everywhere still goes down onto the desk (the owner's complaint).
final class LiveTopsGlassTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    func testAGlassTableOverAShelfKeepsTheGreenOnTheTableNotTheShelf() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let box = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }).topY
        let shelf = LiveTopsRoom.Surface(y: box - 0.14, x: 0.9...1.5, z: 1.2...1.8)
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.8), at: [shelf], start: 0, seconds: 6)
        XCTAssertEqual(live.state(of: table.id), .onTheBox(y: box), "the glass, as the box says")
        // Third round m-5: the recorder says how far the person was when the glass rule put it on its box too.
        XCTAssertNotNil(live.lookMeters(of: table.id))
    }

    func testABoxDrawnTooTallOverADeskThatReadsEverywhereGoesDownOntoTheDesk() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.87)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.8), at: [LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.2...1.8)],
                          start: 0, seconds: 6)
        XCTAssertEqual(live.state(of: table.id), .found(y: deskY))
    }

    // MARK: - Third round SF-4: floor seen past a desk's edge or through a gap is no glass

    func testABoxTenCentimetresOverADeskReachingPastItsBackEdgeStaysOnTheDesk() throws {
        // The box holds the monitor (10 cm over the desk) and reaches 20 cm past the desk's back edge.
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.8, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let desk = LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.1...1.7)
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: [desk], start: 0, seconds: 15)
        XCTAssertEqual(live.state(of: table.id), .found(y: deskY), "on the desk, not on the box 10 cm over it")
    }

    func testTwoDesksJoinedUnderOneBoxWithAGapBetweenThemStayOnTheDesks() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.6, depth: 0.6, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let desks = [LiveTopsRoom.Surface(y: deskY, x: 0.7...1.4, z: 1.2...1.8), LiveTopsRoom.Surface(y: deskY, x: 1.6...2.3, z: 1.2...1.8)]
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: desks, start: 0, seconds: 15)
        XCTAssertEqual(live.state(of: table.id), .found(y: deskY), "a 20 cm gap between the desks is no glass")
        var spot = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == table.id })
        spot.position = SIMD3(1.0, spot.position.y, 1.5)
        XCTAssertEqual(live.spot(for: spot).y, deskY, accuracy: 0.004)
    }
}
