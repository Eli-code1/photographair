import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, S-new-3: the green falls back to the scan's box only after 8 s with the person close
/// enough to read the top (the guide's close range) and the top in view; a top that fell back is still looked at up
/// close, and a live reading replaces the box height.
final class LiveTopsFallbackTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    func testFromTheDoorwayTheDeskIsNeverDrawnOnItsBox() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        // Five metres away, the desk on the screen, every ray at a grazing angle meeting nothing that counts.
        let doorway = SIMD3<Float>(1.5, floorY + 1.4, -3.5)
        LiveTopsRoom.look(&live, from: doorway, at: [], start: 0, seconds: 20)
        XCTAssertEqual(live.state(of: desk.id), .looking, "too far to read it, so no fallback")
    }

    func testATopOnItsBoxIsStillReadUpCloseAndTheLiveHeightReplacesTheBox() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let box = try XCTUnwrap(spots.patches.first { $0.objectID == desk.id }).topY
        let close = SIMD3<Float>(1.5, floorY + 1.4, 0.6)
        LiveTopsRoom.look(&live, from: close, at: [], start: 0, seconds: 9)
        XCTAssertEqual(live.state(of: desk.id), .onTheBox(y: box), "8 s close by with nothing read: on its box")
        XCTAssertLessThanOrEqual(live.lookMeters(of: desk.id) ?? 99, CO2GuideConstants.closeLeaveMeters, "the recorder says how far the person was")
        // The real top reads now (a cloth laid on the glass): it replaces the box.
        let realY = box + 0.05
        LiveTopsRoom.look(&live, from: close, at: [LiveTopsRoom.Surface(y: realY, x: 0.9...2.1, z: 1.2...1.8)], start: 9, seconds: 6)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, realY, accuracy: 0.004)
    }
}
