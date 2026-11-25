import XCTest
@testable import IndoorAirMapperCore

/// Audit CO2UI-4: a sensor chosen while another was being set up was never set up, and Start was offered.
final class CO2SetupQueueTests: XCTestCase {
    func testTheFirstChoiceIsSetUpAtOnce() {
        var queue = CO2SetupQueue()
        XCTAssertEqual(queue.chose("A"), .setUpNow)
        XCTAssertEqual(queue.settingUp, "A")
    }

    func testASensorChosenDuringASetupIsSetUpWhenItEnds() {
        var queue = CO2SetupQueue()
        _ = queue.chose("A")
        XCTAssertEqual(queue.chose("B"), .waitForTheOne)
        XCTAssertTrue(queue.holdsStart, "Start waits for the chosen sensor")
        XCTAssertEqual(queue.ended(), "B")
        XCTAssertEqual(queue.settingUp, "B")
        XCTAssertNil(queue.ended())
        XCTAssertNil(queue.settingUp)
        XCTAssertFalse(queue.holdsStart)
    }

    func testChoosingTheFirstAgainDropsTheWaitingOne() {
        var queue = CO2SetupQueue()
        _ = queue.chose("A")
        _ = queue.chose("B")
        XCTAssertEqual(queue.chose("A"), .alreadyUnderWay)
        XCTAssertNil(queue.ended())
    }

    func testTheLastChoiceWins() {
        var queue = CO2SetupQueue()
        _ = queue.chose("A")
        _ = queue.chose("B")
        _ = queue.chose("C")
        XCTAssertEqual(queue.ended(), "C")
    }
}
