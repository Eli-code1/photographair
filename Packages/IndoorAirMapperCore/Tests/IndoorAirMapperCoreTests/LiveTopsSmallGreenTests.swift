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
        let marked = try XCTUnwrap(spots.fallback?.position)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let boxY = floorY + 0.9
        let counterY = boxY + 0.09
        // Only a small strip of the real top through the marked spot's middle reads (one place), so it never agrees
        // at three.
        let camera = SIMD3<Float>(marked.x, boxY + 0.8, 1.0)
        let strip = LiveTopsRoom.Surface(y: counterY, x: (marked.x - 0.03)...(marked.x + 0.03), z: 0.2...0.4)
        LiveTopsRoom.look(&live, from: camera, at: [strip], start: 0, seconds: 10)
        guard case .onTheBox(let y) = live.state(of: shelf.id) else { return XCTFail("falls back after 8 s close by") }
        XCTAssertEqual(y, counterY, accuracy: 0.004, "on the real top it saw, not 9 cm under it")
    }
}
