import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-2, and its third round SF-5: Place Here on the spot stores the real height the ray
/// straight down met whenever it lies within the range the live tops look in, never the box height over a real
/// reading. A found top stores its level (the ring's height); a top drawn on its box never stores a height under a real
/// surface the ray met, nor the shelf seen through a glass top under the box.
final class LiveTopsPlaceHereTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    func testPlaceHereWhileTheTopIsStillLookedForStoresTheRealHeightTheRayMet() throws {
        // The owner's vanity: the box 9 cm under the real counter, Place Here before the counter is agreed.
        let vanity = try LiveTopsRoom.standing("storage", x: 1.5, z: 0.525, width: 0.9, depth: 0.55, height: 0.76)
        let geometry = try LiveTopsRoom.room([vanity])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == vanity.id })
        let live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        XCTAssertEqual(live.state(of: vanity.id), .looking)
        let counter = target.position + SIMD3(0, 0.09, 0)
        XCTAssertEqual(live.placeHere(counter, on: target).y, counter.y, accuracy: 1e-5, "the real counter, not 9 cm inside it")
        XCTAssertEqual(live.placeHere(counter, on: target).x, counter.x)
        let farUnder = target.position - SIMD3(0, 0.5, 0)
        XCTAssertEqual(live.placeHere(farUnder, on: target).y, live.spot(for: target).y, accuracy: 1e-5,
                       "a hit outside the range the tops are looked for in is no top")
    }

    func testPlaceHereOnATopOnItsBoxNeverStoresUnderARealSurface() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.4, 0.6), at: [], start: 0, seconds: 9)
        guard case .onTheBox(let box) = live.state(of: desk.id) else { return XCTFail("on its box") }
        let book = target.position + SIMD3(0, 0.07, 0)
        XCTAssertEqual(live.placeHere(book, on: target).y, book.y, accuracy: 1e-5, "on the book the sensor stands on")
        let shelfUnderTheGlass = target.position - SIMD3(0, 0.14, 0)
        XCTAssertEqual(live.placeHere(shelfUnderTheGlass, on: target).y, box, accuracy: 1e-5, "the glass, not the shelf seen through it")
    }

    func testPlaceHereOnAFoundTopStoresItsLevel() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.78
        for (x, z) in [(1.0, 1.3), (1.3, 1.7), (1.9, 1.35)] as [(Float, Float)] { live.read(SIMD3(x, deskY, z), normal: up) }
        let onTheDesk = SIMD3(target.position.x, deskY + 0.004, target.position.z)
        XCTAssertEqual(live.placeHere(onTheDesk, on: target).y, live.spot(for: target).y, accuracy: 1e-5, "the ring's height")
        XCTAssertEqual(live.spot(for: target).y, deskY, accuracy: 0.004)
    }

    // MARK: - Fourth round m-A and m-B

    func testPlaceHereWhileLookedForTakesAHitUnderTheBoxOnlyWhenAnotherPlaceAgrees() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let box = live.spot(for: target).y
        // A shelf under a glass top, or a bench under the box's overhang, 14 cm under the box, read only here.
        let under = target.position - SIMD3(0, 0.14, 0)
        XCTAssertEqual(live.placeHere(under, on: target).y, box, accuracy: 1e-5, "one hit under the box isn't the top")
        // A desk under a box drawn too tall reads the same height 30 cm away within a second.
        live.read(SIMD3(target.position.x + 0.3, under.y, target.position.z), normal: up)
        XCTAssertEqual(live.state(of: table.id), .looking)
        XCTAssertEqual(live.placeHere(under, on: target).y, under.y, accuracy: 1e-5, "two places agree: the desk")
    }

    func testPlaceHereOnAFoundTopTakesTheBookTheSensorStandsOn() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        for (x, z) in [(1.0, 1.3), (1.3, 1.7), (1.9, 1.35)] as [(Float, Float)] { live.read(SIMD3(x, deskY, z), normal: up) }
        let book = SIMD3(target.position.x, deskY + 0.08, target.position.z)
        XCTAssertEqual(live.placeHere(book, on: target).y, book.y, accuracy: 1e-5, "the sensor sits on the book, 8 cm over the desk")
    }
}
