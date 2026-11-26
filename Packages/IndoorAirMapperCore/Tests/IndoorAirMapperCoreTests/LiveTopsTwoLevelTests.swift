import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, S-new-1: one box over two real levels (an island with a raised bar, a desk with a lower
/// return) gets each part of its green on its own level, so the ring, the see-through sensor, the aim's check mark
/// and Place Here all sit on the real surface there. Things standing on a top still never set its height.
final class LiveTopsTwoLevelTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    private func target(_ spots: MonitorPlacementSpots, id: UUID, at x: Float, _ z: Float) throws -> MonitorPlacementTarget {
        var target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == id })
        target.position = SIMD3(x, target.position.y, z)
        return target
    }

    private func isDrawn(_ shown: MonitorPlacementSpots, at point: SIMD3<Float>) -> Bool {
        shown.patches.flatMap(\.rectangles).contains { $0.contains(point, heightToleranceMeters: 0.01) }
    }

    func testAnIslandWithABarAndACounterUnderOneBoxGetsEachGreenOnItsOwnLevel() throws {
        // One box 1.8 by 0.9 m, its top at the bar (1.05 m). The bar is the back 30 cm; the counter in front is 0.90 m.
        let island = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.8, depth: 0.9, height: 1.05)
        let geometry = try LiveTopsRoom.room([island])
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        XCTAssertTrue(zones.spots.patches.contains { $0.objectID == island.id }, "the island has green")
        var live = MonitorSpotLiveTops(spots: zones.spots, geometry: geometry)
        let barY = floorY + 1.05
        let counterY = floorY + 0.90
        for x: Float in [0.9, 1.5, 2.1] { live.read(SIMD3(x, barY, 1.8), normal: up) }
        for x: Float in [0.9, 1.5, 2.1] { live.read(SIMD3(x, counterY, 1.3), normal: up) }
        let shown = live.shown(zones.spots)
        let onTheBar = SIMD3<Float>(1.5, barY, 1.85)
        let onTheCounter = SIMD3<Float>(1.5, counterY, 1.2)
        XCTAssertTrue(isDrawn(shown, at: onTheBar), "the green over the bar lies on the bar")
        XCTAssertFalse(isDrawn(shown, at: SIMD3(1.5, counterY, 1.85)), "not 15 cm inside it")
        XCTAssertTrue(isDrawn(shown, at: onTheCounter), "the green over the counter lies on the counter")
        let showing = zones.showing(shown)
        XCTAssertEqual(showing.aim(at: onTheBar)?.look, .good, "the aim on the bar gets its check mark")
        XCTAssertEqual(showing.aim(at: onTheCounter)?.look, .good)
        // The ring, the see-through sensor and Place Here on a spot of either part.
        let barSpot = try target(zones.spots, id: island.id, at: 1.5, 1.85)
        let counterSpot = try target(zones.spots, id: island.id, at: 1.5, 1.2)
        XCTAssertEqual(live.spot(for: barSpot).y, barY, accuracy: 0.004)
        XCTAssertEqual(live.spot(for: counterSpot).y, counterY, accuracy: 0.004)
        XCTAssertTrue(live.showsGreen(under: barSpot))
        XCTAssertFalse(live.refuses(barSpot))
    }

    func testADeskWithAReturnSixCentimetresLowerKeepsBothLevels() throws {
        // One box 1.4 by 0.6 m at 0.76 m; its right 45 cm is a return at 0.70 m.
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.4, depth: 0.6, height: 0.76)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.76
        let returnY = floorY + 0.70
        for (x, z) in [(0.9, 1.3), (1.2, 1.7), (1.5, 1.3)] as [(Float, Float)] { live.read(SIMD3(x, deskY, z), normal: up) }
        for (x, z) in [(1.85, 1.3), (2.1, 1.5), (1.85, 1.7)] as [(Float, Float)] { live.read(SIMD3(x, returnY, z), normal: up) }
        XCTAssertEqual(live.spot(for: try target(spots, id: desk.id, at: 2.0, 1.5)).y, returnY, accuracy: 0.004,
                       "Place Here on the return stores the return's height")
        XCTAssertEqual(live.spot(for: try target(spots, id: desk.id, at: 1.2, 1.5)).y, deskY, accuracy: 0.004,
                       "not moved 6 cm down into the desk")
        XCTAssertTrue(isDrawn(live.shown(spots), at: SIMD3(1.2, deskY, 1.5)))
    }

    func testARiserAtTheBackOfTheDeskStillLeavesTheWholeGreenOnTheDesk() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let riserY = deskY + 0.12
        for x: Float in [1.25, 1.45, 1.65] {
            for z: Float in [1.6, 1.75] { live.read(SIMD3(x, riserY, z), normal: up) }
        }
        for (x, z) in [(1.0, 1.3), (1.3, 1.3), (1.7, 1.3), (2.0, 1.45)] as [(Float, Float)] { live.read(SIMD3(x, deskY, z), normal: up) }
        XCTAssertEqual(live.spot(for: try target(spots, id: desk.id, at: 1.45, 1.7)).y, deskY, accuracy: 0.004,
                       "the spot over the riser stands on the desk, not on the riser")
        XCTAssertFalse(isDrawn(live.shown(spots), at: SIMD3(1.45, riserY, 1.7)))
    }
}
