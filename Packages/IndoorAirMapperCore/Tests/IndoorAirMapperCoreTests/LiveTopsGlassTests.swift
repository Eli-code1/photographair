import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-3: a glass table over a shelf. The LiDAR reads through the glass, so the only
/// level it finds is the shelf under it and most looks meet nothing. The green stays on the table's box then. A box
/// drawn too tall over a real desk that reads everywhere still goes down onto the desk (the owner's complaint).
final class LiveTopsGlassTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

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

    // MARK: - Fourth round SF-A and SF-C

    private func isDrawn(_ shown: MonitorPlacementSpots, at point: SIMD3<Float>) -> Bool {
        shown.patches.flatMap(\.rectangles).contains { $0.contains(point, heightToleranceMeters: 0.01) }
    }

    /// The glass table over a shelf under its left half (five of its eight points see the floor), on its box.
    private func glassOverAHalfShelf() throws -> (live: MonitorSpotLiveTops, table: RoomObject, box: Float, shelfY: Float) {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let box = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }).topY
        let shelf = LiveTopsRoom.Surface(y: box - 0.14, x: 0.9...1.5, z: 1.2...1.8)
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.8), at: [shelf], start: 0, seconds: 6)
        XCTAssertEqual(live.state(of: table.id), .onTheBox(y: box))
        return (live, table, box, shelf.y)
    }

    func testACameraRayThatMeetsTheShelfAwayFromAFloorPointDoesNotUndoTheGlass() throws {
        var (live, table, box, shelfY) = try glassOverAHalfShelf()
        // The person steps sideways: from there the camera's rays to the floor points meet the shelf 20 cm aside.
        var now: TimeInterval = 6
        while now < 20 {
            if let probe = live.nextProbe(at: now, from: SIMD3(2.4, floorY + 1.2, 1.0)) {
                let aside = probe.point.x > 1.5 ? SIMD3<Float>(1.4, shelfY, probe.point.z) : SIMD3(probe.point.x, shelfY, probe.point.z)
                live.probed(probe, hit: MonitorSpotLiveTops.Hit(position: aside, normal: up), inView: true, at: now)
            }
            now += 0.1
        }
        XCTAssertEqual(live.state(of: table.id), .onTheBox(y: box), "a hit away from a point says nothing about what lies under it")
    }

    func testWhenTheGlassRuleIsUndoneTheTopIsReadAgain() throws {
        var (live, table, _, shelfY) = try glassOverAHalfShelf()
        // A tray slid onto the floor part of the shelf: the rays straight down at the floor points now meet it.
        var now: TimeInterval = 6
        while now < 20, case .onTheBox = live.state(of: table.id) {
            if let probe = live.nextProbe(at: now, from: SIMD3(1.5, floorY + 1.5, 0.8)) {
                let under = SIMD3<Float>(probe.point.x, shelfY, probe.point.z)
                live.probed(probe, hit: MonitorSpotLiveTops.Hit(position: under, normal: up), inView: true, at: now)
            }
            now += 0.1
        }
        XCTAssertEqual(live.state(of: table.id).drawnY ?? 0, shelfY, accuracy: 0.004)
        let tray = LiveTopsRoom.Surface(y: shelfY, x: 0.9...2.1, z: 1.2...1.8)
        let looks = LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.8), at: [tray], start: now, seconds: 5)
        XCTAssertGreaterThanOrEqual(looks, 2 * MonitorSpotLiveTops.probePointsPerTop, "each of its points is read twice again")
    }

    func testTheGreenOverTheFloorPastADesksBackEdgeIsNotDrawn() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.8, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: [LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.1...1.7)],
                          start: 0, seconds: 15)
        let shown = live.shown(spots)
        XCTAssertTrue(isDrawn(shown, at: SIMD3(1.5, deskY, 1.4)), "on the desk")
        XCTAssertFalse(isDrawn(shown, at: SIMD3(1.5, deskY, 1.86)), "not in the air past its back edge")
        var past = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == table.id })
        past.position = SIMD3(1.5, past.position.y, 1.86)
        XCTAssertTrue(live.refuses(past), "the guide moves off a spot over the floor")
    }

    func testTheGreenOverAGapBetweenTwoDesksIsNotDrawn() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.6, depth: 0.6, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let desks = [LiveTopsRoom.Surface(y: deskY, x: 0.7...1.4, z: 1.2...1.8), LiveTopsRoom.Surface(y: deskY, x: 1.6...2.3, z: 1.2...1.8)]
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: desks, start: 0, seconds: 15)
        let shown = live.shown(spots)
        XCTAssertFalse(isDrawn(shown, at: SIMD3(1.5, deskY, 1.5)), "nothing in the gap")
        XCTAssertTrue(isDrawn(shown, at: SIMD3(1.0, deskY, 1.5)))
        XCTAssertTrue(isDrawn(shown, at: SIMD3(2.0, deskY, 1.5)))
    }

    func testAnLShapedDeskUnderABoxDrawnTooTallStaysOnTheDeskWithoutItsEmptyCorner() throws {
        // The box holds the monitors, 10 cm over the desk; the corner the L leaves empty is 40 percent of the box.
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.4, depth: 0.8, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        let desk = [LiveTopsRoom.Surface(y: deskY, x: 0.8...2.2, z: 1.1...1.45), LiveTopsRoom.Surface(y: deskY, x: 0.8...1.2, z: 1.45...1.9)]
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: desk, start: 0, seconds: 15)
        XCTAssertEqual(live.state(of: table.id), .found(y: deskY), "no glass: the L reads at most of its points")
        let shown = live.shown(spots)
        XCTAssertTrue(isDrawn(shown, at: SIMD3(1.0, deskY, 1.3)))
        XCTAssertFalse(isDrawn(shown, at: SIMD3(1.9, deskY, 1.75)), "nothing in the air over the empty corner")
    }
}
