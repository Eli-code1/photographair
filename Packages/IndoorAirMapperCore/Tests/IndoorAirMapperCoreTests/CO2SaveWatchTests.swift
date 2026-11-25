import XCTest
@testable import IndoorAirMapperCore

/// Audit CO2UI-7: a CO2 save that failed only went to the flight recorder, and the page carried on as if it had
/// worked ("Reading now" for a reading that didn't exist after a relaunch).
final class CO2SaveWatchTests: XCTestCase {
    private func reading(_ second: TimeInterval) -> CO2Reading {
        CO2Reading(time: Date(timeIntervalSince1970: 1_800_000_000 + second), co2PPM: 700, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: "Aranet4 12345", source: .live)
    }

    func testAFailedSaveOfTheReadingsListSaysSoUntilASaveWorks() {
        var watch = CO2SaveWatch()
        XCTAssertNil(watch.line)
        watch.sessionsSaved(false)
        XCTAssertEqual(watch.line, CO2SessionText.notSaved)
        watch.sessionsSaved(true)
        XCTAssertNil(watch.line)
    }

    func testReadingsThatCouldNotBeSavedAreTriedAgainWithTheNext() {
        var watch = CO2SaveWatch()
        watch.readingsFailed([reading(0)])
        XCTAssertEqual(watch.line, CO2SessionText.notSaved)
        XCTAssertEqual(watch.toSave(with: [reading(60)]), [reading(0), reading(60)])
        watch.readingsSaved()
        XCTAssertNil(watch.line)
        XCTAssertEqual(watch.toSave(with: [reading(120)]), [reading(120)])
    }

    func testBothMustBeSavedBeforeTheLineGoes() {
        var watch = CO2SaveWatch()
        watch.sessionsSaved(false)
        watch.readingsFailed([reading(0)])
        watch.sessionsSaved(true)
        XCTAssertNotNil(watch.line)
        watch.readingsSaved()
        XCTAssertNil(watch.line)
    }

    func testTheLineIsInTheWordChecks() {
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.notSaved))
        XCTAssertFalse(CO2SessionText.notSaved.contains("\u{2014}"))
    }
}
