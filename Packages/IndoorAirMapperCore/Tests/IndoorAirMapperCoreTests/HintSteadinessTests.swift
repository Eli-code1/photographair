import XCTest
@testable import IndoorAirMapperCore

/// Task 83: hints during the scan neither flash nor flicker.
final class HintSteadinessTests: XCTestCase {
    func testAHintThatComesAndGoesInAMomentNeverShows() {
        var s = HintSteadiness()
        XCTAssertNil(s.shown(for: "Point the iPad at the walls on another side of the room too.", at: 8.0))
        XCTAssertNil(s.shown(for: nil, at: 8.26), "it flashed for 0.26 s in Eli's scan")
        XCTAssertNil(s.shown(for: nil, at: 10))
    }

    func testAHintShowsOnceItHolds() {
        var s = HintSteadiness()
        XCTAssertNil(s.shown(for: "A", at: 10))
        XCTAssertNil(s.shown(for: "A", at: 11))
        XCTAssertEqual(s.shown(for: "A", at: 11.5), "A")
        XCTAssertEqual(s.shown(for: "A", at: 20), "A")
    }

    func testAShownHintStaysThreeSecondsThenGoes() {
        var s = HintSteadiness()
        _ = s.shown(for: "A", at: 0)
        XCTAssertEqual(s.shown(for: "A", at: 1.5), "A")
        XCTAssertEqual(s.shown(for: nil, at: 2), "A", "still readable")
        XCTAssertEqual(s.shown(for: nil, at: 4.4), "A")
        XCTAssertNil(s.shown(for: nil, at: 4.6))
    }

    func testANewHintReplacesTheOldOneOnceSteady() {
        var s = HintSteadiness()
        _ = s.shown(for: "A", at: 0)
        XCTAssertEqual(s.shown(for: "A", at: 1.5), "A")
        XCTAssertEqual(s.shown(for: "B", at: 5), "A", "B has not held yet")
        XCTAssertEqual(s.shown(for: "B", at: 6.5), "B")
    }

    // MARK: - The reminder to look up comes once the walls are covered

    func testTheLookUpReminderWaitsForTheWalls() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        reminder.observe(pitchDegrees: 0, elapsedSeconds: 12, wallsCovered: false)
        XCTAssertNil(reminder.shownSinceSeconds, "still scanning the walls")
        reminder.observe(pitchDegrees: 0, elapsedSeconds: 20, wallsCovered: true)
        XCTAssertEqual(reminder.shownSinceSeconds, 20)
    }

    func testTheLookUpReminderComesAnywayAfterThirtySeconds() {
        var reminder = ScanLookUpReminder(searchesForVents: true)
        reminder.observe(pitchDegrees: 0, elapsedSeconds: 29, wallsCovered: false)
        XCTAssertNil(reminder.shownSinceSeconds)
        reminder.observe(pitchDegrees: 0, elapsedSeconds: 30, wallsCovered: false)
        XCTAssertEqual(reminder.shownSinceSeconds, 30)
    }
}
