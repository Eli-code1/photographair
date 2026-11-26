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

    // MARK: - Third round

    func testALongGlassTableSeenFromOneEndFallsBackToItsBox() throws {
        // SF-3: a 2.4 m glass dining table, the person at one end looking along it. Its far half is over 2 m away.
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.4, depth: 0.8, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let box = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }).topY
        let atOneEnd = SIMD3<Float>(0.1, floorY + 1.4, 1.5)
        LiveTopsRoom.look(&live, from: atOneEnd, at: [], start: 0, seconds: 9)
        XCTAssertEqual(live.state(of: table.id), .onTheBox(y: box), "close to its near end for 8 s: on its box")
    }

    func testFromTheDoorwayTheLooksStopAfterAWhileAndStartAgainUpClose() throws {
        // m-3: the raycasts for a top seen only from afar end after a bounded time.
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let doorway = SIMD3<Float>(1.5, floorY + 1.4, -3.5)
        XCTAssertGreaterThan(LiveTopsRoom.look(&live, from: doorway, at: [], start: 0, seconds: 10), 0)
        XCTAssertEqual(LiveTopsRoom.look(&live, from: doorway, at: [], start: 10, seconds: 10), 0, "no more raycasts from afar")
        XCTAssertTrue(live.isSettled(from: doorway, inView: { _ in true }), "nor the aim's raycast for it")
        XCTAssertEqual(live.state(of: desk.id), .looking)
        let close = SIMD3<Float>(1.5, floorY + 1.4, 0.6)
        XCTAssertFalse(live.isSettled(from: close, inView: { _ in true }))
        XCTAssertGreaterThan(LiveTopsRoom.look(&live, from: close, at: [], start: 20, seconds: 1), 0, "looked at again up close")
    }

    func testTheEightSecondsDoNotSlowDownWithManyTopsInView() throws {
        // m-4: eight glass side tables round the person, every one within 2 m and on the screen.
        var tables: [RoomObject] = []
        for (x, z) in [(0.6, 0.6), (1.5, 0.6), (2.4, 0.6), (0.6, 1.5), (2.4, 1.5), (0.6, 2.4), (1.5, 2.4), (2.4, 2.4)] as [(Float, Float)] {
            tables.append(try LiveTopsRoom.standing("table", x: x, z: z, width: 0.5, depth: 0.5, height: 0.75))
        }
        let geometry = try LiveTopsRoom.room(tables)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertGreaterThanOrEqual(live.objectIDs.count, 6, "most tables have green")
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.4, 1.5), at: [], start: 0, seconds: 10)
        for id in live.objectIDs {
            guard case .onTheBox = live.state(of: id) else { return XCTFail("every table on its box within about 8 s, not 16") }
        }
    }

    func testUpCloseWithOnlyTheFarEndOnTheScreenTheEightSecondsDoNotCount() throws {
        // Fourth round m-E: at the near end of a long wooden table, looking at its far end; the near end is below
        // the screen and the far points read nothing at that angle.
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 2.4, depth: 0.8, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let atOneEnd = SIMD3<Float>(0.1, floorY + 1.4, 1.5)
        let onlyTheFarEnd: (SIMD3<Float>) -> Bool = { simd_distance(SIMD2($0.x, $0.z), SIMD2(atOneEnd.x, atOneEnd.z)) > 2.05 }
        LiveTopsRoom.look(&live, from: atOneEnd, at: [], start: 0, seconds: 12, inView: onlyTheFarEnd)
        XCTAssertEqual(live.state(of: table.id), .looking, "no look up close yet, so no fallback")
    }
}
