import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-2: Place Here on the spot stores where the see-through sensor stands, also while
/// the top is still looked for (the grey sensor on the box) or drawn on its box.
final class LiveTopsPlaceHereTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    func testPlaceHereOnATopStillLookedForOrOnItsBoxStoresTheSensorsHeight() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        // A book on the spot: the ray straight down meets it 7 cm over the box.
        let book = target.position + SIMD3(0, 0.07, 0)
        XCTAssertEqual(live.placeHere(book, on: target).y, live.spot(for: target).y, accuracy: 1e-5, "still looked for")
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.4, 0.6), at: [], start: 0, seconds: 9)
        guard case .onTheBox = live.state(of: desk.id) else { return XCTFail("on its box") }
        XCTAssertEqual(live.placeHere(book, on: target).y, live.spot(for: target).y, accuracy: 1e-5, "on its box")
        XCTAssertEqual(live.placeHere(book, on: target).x, book.x)
    }
}
