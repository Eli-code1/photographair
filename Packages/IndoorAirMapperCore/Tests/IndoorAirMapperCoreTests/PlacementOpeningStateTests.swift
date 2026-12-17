import XCTest
@testable import IndoorAirMapperCore

/// Guidance version 3: placement reads the current door and window states through
/// `RoomOpenings.currentGeometry`. Doors count whatever their state; an open window counts like a door.
final class PlacementOpeningStateTests: XCTestCase {
    private let g = PlacementGuidance.generalGuidance
    private let e = 0.01

    private func door(_ meters: Double, open: Bool?) -> PlacementOpeningDistance {
        PlacementOpeningDistance(name: "Door 1", meters: meters, isOpen: open)
    }

    private func window(_ meters: Double, open: Bool?) -> PlacementOpeningDistance {
        PlacementOpeningDistance(name: "Window 2", meters: meters, isOpen: open)
    }

    private func check(door: PlacementOpeningDistance? = nil, window: PlacementOpeningDistance? = nil) -> PlacementPrincipleCheck {
        PlacementPrinciples.doorsAndWindows(nearestDoor: door, nearestOpenWindow: window?.isOpen == true ? window : nil,
                                            nearestClosedWindow: window?.isOpen == true ? nil : window, g)
    }

    func testTheTableKeepsTheOpenWindowNumbersOfVersionThree() {
        // Version 6 (task 49) keeps the window numbers of version 3.
        XCTAssertEqual(g.version, 6)
        XCTAssertEqual(g.openWindowNotSuggestedWithinMeters, 1.0)
        XCTAssertEqual(g.openWindowPreferredFromMeters, 2.0)
        XCTAssertEqual(g.windowPreferredFromMeters, 1.0)
    }

    func testADoorCountsWhateverItsState() {
        for open in [true, false, nil] as [Bool?] {
            XCTAssertEqual(check(door: door(g.doorNotSuggestedWithinMeters - e, open: open)).mark, .notSuggested)
            XCTAssertEqual(check(door: door(g.doorPreferredFromMeters - e, open: open)).mark, .weak)
            XCTAssertEqual(check(door: door(g.doorPreferredFromMeters, open: open)).mark, .fits)
        }
    }

    func testAnOpenWindowCountsLikeADoor() {
        XCTAssertEqual(check(window: window(g.openWindowNotSuggestedWithinMeters - e, open: true)).mark, .notSuggested)
        XCTAssertEqual(check(window: window(g.openWindowPreferredFromMeters - e, open: true)).mark, .weak)
        XCTAssertEqual(check(window: window(g.openWindowPreferredFromMeters, open: true)).mark, .fits)
    }

    func testAClosedOrNotKnownWindowIsOnlyAWeaknessBelowOneMeter() {
        for open in [false, nil] as [Bool?] {
            XCTAssertEqual(check(window: window(0.1, open: open)).mark, .weak)
            XCTAssertEqual(check(window: window(g.windowPreferredFromMeters, open: open)).mark, .fits)
        }
    }

    func testWhyHereNamesTheStateItUsed() {
        XCTAssertTrue(check(window: window(1.4, open: true)).sentence.contains("1.4 m from Window 2, which is open"), check(window: window(1.4, open: true)).sentence)
        XCTAssertTrue(check(window: window(0.6, open: false)).sentence.contains("0.6 m from Window 2, which is closed"))
        XCTAssertTrue(check(window: window(0.6, open: nil)).sentence.contains("Window 2, which nobody has marked open or closed"))
        XCTAssertTrue(check(door: door(0.8, open: false)).sentence.contains("0.8 m from Door 1, which is closed"))
        XCTAssertFalse(check(window: window(1.4, open: true)).sentence.contains("\u{2014}"))
    }

    func testPlacementGeometryReadsTheCurrentStatesAndTheNames() throws {
        let geometry = try OpeningTestRooms.classroom()
        let room = OpeningTestRooms.room(doors: .closed, windows: .partiallyOpen)
        let annotations = RoomAnnotations(roomID: room.id)
        let openings = RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: OpeningStateLog(roomID: room.id))
        let placement = try XCTUnwrap(PlacementGeometry(geometry: openings.currentGeometry(geometry), annotations: annotations))
        let windows = placement.openings.filter { $0.kind == .window }
        XCTAssertEqual(Set(windows.compactMap(\.name)), ["Window 1", "Window 2"])
        XCTAssertTrue(windows.allSatisfy { $0.isOpen == true }, "partly open counts as open")
        XCTAssertTrue(placement.openings.filter { $0.kind == .door }.allSatisfy { $0.isOpen == false })
    }
}
