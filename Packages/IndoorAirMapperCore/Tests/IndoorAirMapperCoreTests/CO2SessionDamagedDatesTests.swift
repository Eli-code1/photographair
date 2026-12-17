import XCTest
@testable import IndoorAirMapperCore

/// A damaged co2-sessions.json can hold any start and stop. The minutes of a reading were made one by one from the
/// start to the stop, so a start in the year 1 asked for about a billion minutes when the CO2 page opened, which
/// runs the iPad out of memory and stops the app.
final class CO2SessionDamagedDatesTests: XCTestCase {
    func testAReadingNeverHasMoreMinutesThanTheSensorCanHold() {
        let stop = Date(timeIntervalSince1970: 1_800_000_000)
        let start = stop.addingTimeInterval(-2 * 365 * 24 * 3600)
        let minutes = CO2SessionRules.minutes(start: start, stop: stop, sensorID: "Aranet4 12345", readings: [])
        XCTAssertEqual(minutes.count, CO2SessionRules.longestMinutes)
        XCTAssertGreaterThanOrEqual(CO2SessionRules.longestMinutes, CO2LogLimit.capacityReadings * 10, "a reading on the sensor's longest interval keeps all its minutes")
    }

    func testAnOrdinaryReadingKeepsAllItsMinutes() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let minutes = CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(90 * 60 + 30), sensorID: "Aranet4 12345", readings: [])
        XCTAssertEqual(minutes.count, 90)
    }
}
