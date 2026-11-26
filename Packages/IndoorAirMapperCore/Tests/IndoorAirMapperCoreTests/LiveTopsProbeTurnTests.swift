import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, S-new-2: a top never in view doesn't hold the looks of the others. Tops in view are
/// looked at first, found tops get their second round, and once every top in view is done the looks stop; a top out
/// of view waits without costing a raycast.
final class LiveTopsProbeTurnTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    func testAShelfNeverInViewDoesNotStopTheDesksSecondRound() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        // A shelf behind the person by the far wall, never on the screen.
        let shelf = try LiveTopsRoom.standing("table", x: 1.5, z: 2.7, width: 1.0, depth: 0.3, height: 1.0)
        let geometry = try LiveTopsRoom.room([desk, shelf])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.contains { $0.objectID == shelf.id }, "the shelf has green")
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let riserY = deskY + 0.12
        // The riser at the back of the desk is read first: on its own it is the desk's top for now.
        for (x, z) in [(1.25, 1.6), (1.45, 1.75), (1.65, 1.6)] as [(Float, Float)] { live.read(SIMD3(x, riserY, z), normal: up) }
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, riserY, accuracy: 0.004)
        let surfaces = [LiveTopsRoom.Surface(y: riserY, x: 1.2...1.8, z: 1.55...1.8),
                        LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.2...1.8)]
        let camera = SIMD3<Float>(1.5, floorY + 1.4, 0.7)
        let inView: (SIMD3<Float>) -> Bool = { $0.z < 2.3 }
        LiveTopsRoom.look(&live, from: camera, at: surfaces, start: 0, seconds: 6, inView: inView)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004, "the desk's second round brought it down")
        XCTAssertEqual(live.state(of: shelf.id), .looking, "the shelf waits")
        XCTAssertTrue(live.isSettled(from: camera, inView: inView), "every top in view is done")
        XCTAssertFalse(live.isSettled, "the shelf is still to be looked at once it is in view")
        XCTAssertEqual(LiveTopsRoom.look(&live, from: camera, at: surfaces, start: 6, seconds: 3, inView: inView), 0,
                       "no more raycasts while only the shelf is left and it isn't in view")
    }

    func testFoundTopsTakeTurnsWithATopStillLookedFor() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.0, z: 1.5, width: 0.8, depth: 0.6, height: 0.75)
        let table = try LiveTopsRoom.standing("table", x: 2.2, z: 1.5, width: 0.6, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk, table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        for (x, z) in [(0.7, 1.3), (1.0, 1.7), (1.3, 1.3)] as [(Float, Float)] { live.read(SIMD3(x, deskY, z), normal: up) }
        XCTAssertNotNil(live.state(of: desk.id).drawnY)
        // The table is a glass top no ray reads; the desk is in view too.
        var deskLooks = 0
        var now: TimeInterval = 0
        while now < 2 {
            if let probe = live.nextProbe(at: now, from: SIMD3(1.6, floorY + 1.4, 0.6), inView: { _ in true }) {
                if probe.objectID == desk.id { deskLooks += 1 }
                live.probed(probe, hit: nil, inView: true, at: now)
            }
            now += 0.1
        }
        XCTAssertGreaterThanOrEqual(deskLooks, 5, "every other look goes to the found desk")
    }

    func testAReturnThatComesIntoViewAfterTheDeskWasReadGetsItsOwnLevel() throws {
        // Third round SF-2: the person faces the main desk first; its lower return at the right is off the screen.
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.4, depth: 0.6, height: 0.76)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.76
        let returnY = floorY + 0.70
        let surfaces = [LiveTopsRoom.Surface(y: deskY, x: 0.8...1.75, z: 1.2...1.8),
                        LiveTopsRoom.Surface(y: returnY, x: 1.75...2.2, z: 1.2...1.8)]
        let facingTheDesk = SIMD3<Float>(1.2, floorY + 1.4, 0.7)
        let onlyTheDesk: (SIMD3<Float>) -> Bool = { $0.x < 1.7 }
        LiveTopsRoom.look(&live, from: facingTheDesk, at: surfaces, start: 0, seconds: 5, inView: onlyTheDesk)
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004)
        XCTAssertTrue(live.isSettled(from: facingTheDesk, inView: onlyTheDesk), "the part in view is read through")
        XCTAssertFalse(live.isSettled, "the return's part still waits for its looks")
        // The person turns to the return.
        LiveTopsRoom.look(&live, from: SIMD3(1.9, floorY + 1.4, 0.8), at: surfaces, start: 5, seconds: 5)
        var onTheReturn = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == desk.id })
        onTheReturn.position = SIMD3(2.05, onTheReturn.position.y, 1.5)
        XCTAssertEqual(live.spot(for: onTheReturn).y, returnY, accuracy: 0.004, "the return's green lies on the return, not 6 cm over it")
    }
}
