import XCTest
@testable import IndoorAirMapperCore

/// The owner, 2026-11-06: a calm word before Stop when the fresh air couldn't be worked out.
final class CO2StopWarningTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
    }
    private func warning(_ minutes: Double, _ look: CO2ReadingCoach.Look) -> CO2StopWarning? {
        CO2StopWarning.make(session: session(), now: start.addingTimeInterval(minutes * 60), look: look)
    }

    func testEnoughMeansStopJustWorks() {
        XCTAssertNil(warning(60, .canTry))
    }

    func testAShortReadingSaysHowLongToLetItRun() throws {
        let result = try XCTUnwrap(warning(10, .tooSoon))
        XCTAssertEqual(result.title, "Stop the reading now?")
        XCTAssertEqual(result.message, "There aren't enough readings yet to work out the room's air exchange. Let it run, then close the door and leave the room for about 2 hours with the sensor running before you stop.")
        XCTAssertEqual(result.stopButton, "Stop Anyway")
        XCTAssertEqual(result.keepButton, "Keep Running")
    }

    func testALongEnoughRunWithTooFewReadingsSaysALittleLonger() throws {
        XCTAssertEqual(try XCTUnwrap(warning(90, .tooSoon)).message, CO2SessionText.stopWarnTooFew)
        XCTAssertEqual(CO2SessionText.stopWarnTooFew, "There aren't enough readings yet to work out the room's air exchange. Let it run a little longer, then close the door and leave the room for about 2 hours with the sensor running before you stop.")
    }

    /// Build 84: CO2 that never fell in an empty room says to leave the room, and a fall under way says to wait.
    func testNoFallInAnEmptyRoomSaysToLeaveTheRoom() throws {
        XCTAssertEqual(try XCTUnwrap(warning(60, .needsEmptyRoom)).message, CO2SessionText.stopWarnNeedsEmptyRoom)
        XCTAssertEqual(try XCTUnwrap(warning(60, .fallUnderWay)).message, CO2SessionText.stopWarnFallUnderWay)
        XCTAssertEqual(try XCTUnwrap(warning(200, .fallNeedsALittleLonger)).message, CO2SessionText.stopWarnFallNeedsALittleLonger)
    }

    func testNoRoomSizeSaysToScan() throws {
        XCTAssertEqual(try XCTUnwrap(warning(60, .needsScan)).message, CO2SessionText.stopWarnNeedsScan)
    }

    func testAReadingPastItsComeBackDateJustStops() {
        XCTAssertNil(warning(4380, .tooSoon), "stopping soon matters more than anything else")
    }

    func testTheWordsAreCalm() {
        for text in CO2StopWarning.allTexts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
            for word in ["tracking", "frame", "coordinate", "relocalize", "features", "settl"] {
                XCTAssertFalse(text.lowercased().contains(word), text)
            }
        }
        XCTAssertEqual(AppMessage.roomCO2StopEarly.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.roomCO2StopEarly.texts, CO2StopWarning.allTexts)
    }
}
