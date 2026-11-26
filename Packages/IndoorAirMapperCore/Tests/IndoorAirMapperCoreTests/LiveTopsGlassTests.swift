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
}
