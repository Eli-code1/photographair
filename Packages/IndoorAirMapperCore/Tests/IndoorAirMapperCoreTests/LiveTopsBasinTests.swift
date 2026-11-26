import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-1: a basin the scan didn't find as a sink is a hole in the counter, never its
/// level; and a counter under a box drawn too tall, whose whole green lies by the sink, is still the counter.
final class LiveTopsBasinTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    func testABasinTheScanMissedIsAHoleInTheCounterNotItsLevel() throws {
        // A vanity with no sink in the scan; the basin 15 cm under the counter in its left half.
        let vanity = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.525, width: 0.9, depth: 0.55, height: 0.85)
        let geometry = try LiveTopsRoom.room([vanity])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let counterY = floorY + 0.85
        let basinY = counterY - 0.15
        for (x, z) in [(1.15, 0.4), (1.4, 0.45), (1.25, 0.65)] as [(Float, Float)] { live.read(SIMD3(x, basinY, z), normal: up) }
        for (x, z) in [(1.08, 0.5), (1.6, 0.5), (1.9, 0.4)] as [(Float, Float)] { live.read(SIMD3(x, counterY, z), normal: up) }
        var spot = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == vanity.id })
        spot.position = SIMD3(1.3, spot.position.y, 0.55)
        XCTAssertEqual(live.spot(for: spot).y, counterY, accuracy: 0.004, "the counter, not the basin")
        XCTAssertFalse(live.shown(spots).patches.flatMap(\.rectangles).contains { $0.contains(SIMD3(1.3, basinY, 0.55), heightToleranceMeters: 0.01) })
    }

    func testACounterUnderABoxDrawnTooTallWithAllOfItsGreenByTheSinkIsStillTheCounter() throws {
        // A narrow vanity: the sink takes all but a 10 cm strip, so every bit of green lies within 10 cm of it. The
        // scan's box is 5 cm taller than the real counter.
        let vanity = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.525, width: 0.52, depth: 0.55, height: 0.85)
        let boxY = floorY + 0.85
        let sink = RoomObject(category: "sink", transform: try LiveTopsRoom.transform(1.45, boxY - 0.1, 0.52),
                              dimensions: CodableVector3(x: 0.42, y: 0.2, z: 0.38))
        let geometry = try LiveTopsRoom.room([sink, vanity])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.contains { $0.objectID == vanity.id } || spots.fallback?.objectID == vanity.id, "the strip has green")
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let counterY = boxY - 0.05
        for z: Float in [0.3, 0.5, 0.75] { live.read(SIMD3(1.73, counterY, z), normal: up) }
        XCTAssertEqual(live.state(of: vanity.id), .found(y: counterY), "the counter by the sink is no basin")
    }

    func testABasinTheScanMissedUnderABoxNineCentimetresLowIsStillAHole() throws {
        // Third round SF-1: the box top 9 cm under the counter, the basin 15 cm under it, so 6 cm under the box.
        let vanity = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.525, width: 0.9, depth: 0.55, height: 0.76)
        let geometry = try LiveTopsRoom.room([vanity])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let counterY = floorY + 0.85
        let basinY = counterY - 0.15
        for (x, z) in [(1.15, 0.4), (1.4, 0.45), (1.25, 0.65)] as [(Float, Float)] { live.read(SIMD3(x, basinY, z), normal: up) }
        for (x, z) in [(1.08, 0.5), (1.6, 0.5), (1.9, 0.4)] as [(Float, Float)] { live.read(SIMD3(x, counterY, z), normal: up) }
        var spot = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == vanity.id })
        spot.position = SIMD3(1.3, spot.position.y, 0.55)
        XCTAssertEqual(live.spot(for: spot).y, counterY, accuracy: 0.004, "the counter, not the basin")
        XCTAssertEqual(live.state(of: vanity.id).drawnY ?? 0, counterY, accuracy: 0.004)
    }

    func testASeventyFiveCentimetreSinkTheScanMissedInATwoMetreCounterIsAHole() throws {
        // Fourth round SF-B: a kitchen counter, its box 9 cm under the real counter, a 75 cm sink the scan missed.
        let counterBox = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.6, width: 2.0, depth: 0.6, height: 0.81)
        let geometry = try LiveTopsRoom.room([counterBox])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let counterY = floorY + 0.90
        let basinY = counterY - 0.16
        for (x, z) in [(1.15, 0.45), (1.5, 0.7), (1.8, 0.5)] as [(Float, Float)] { live.read(SIMD3(x, basinY, z), normal: up) }
        for (x, z) in [(0.7, 0.6), (2.3, 0.6), (1.5, 0.8)] as [(Float, Float)] { live.read(SIMD3(x, counterY, z), normal: up) }
        var spot = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == counterBox.id })
        spot.position = SIMD3(1.5, spot.position.y, 0.6)
        XCTAssertEqual(live.spot(for: spot).y, counterY, accuracy: 0.004, "the counter, not 16 cm down in the sink")
    }
}
