import XCTest
@testable import IndoorAirMapperCore

/// Audit SENS-3: the infection estimate took the whole reading as the time together, so a 1 hour meeting followed by
/// 2 empty hours (the hours that gave the rate) counted as 3 hours. It takes the time people were there, from the form.
final class CO2ExposureHoursTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func minutes(_ count: Int) -> [CO2SessionMinute] {
        (0..<count).map { index in
            let time = start.addingTimeInterval(Double(index) * 60)
            return CO2SessionMinute(index: index, start: time, reading: CO2Reading(time: time, co2PPM: 700, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: "Aranet4 12345", source: .history), flags: [])
        }
    }

    private func air(_ changes: [(Double, Int)]) -> CO2SessionAir {
        CO2SessionAir(peopleChanges: changes.map { .init(at: start.addingTimeInterval($0.0 * 60), people: $0.1) })
    }

    func testAMeetingThenEmptyHoursCountsTheMeetingOnly() throws {
        let hours = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 6), (60, 0)]), minutes: minutes(181)))
        XCTAssertEqual(hours, 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(CO2AirExchange.readingHours(minutes(181))), 3, accuracy: 0.001, "the reading itself is 3 hours")
    }

    func testPeopleWhoArriveLaterCountFromTheirArrival() throws {
        let hours = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 0), (30, 4), (90, 0)]), minutes: minutes(181)))
        XCTAssertEqual(hours, 1, accuracy: 0.001)
    }

    func testSomeoneWhoStaysCountsToTheEnd() throws {
        let hours = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 4), (60, 1)]), minutes: minutes(181)))
        XCTAssertEqual(hours, 3, accuracy: 0.001)
    }

    func testTheHoursUsedAreSavedBesideTheEstimate() {
        var result = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        result.quality = .good
        result.reasons = []
        result.ratePerHour = 2
        result.incomingAir = .outdoorLike
        let made = CO2AirExchange.withRisk(result, air: air([(0, 6), (60, 0)]), volumeCubicMeters: 100, hours: 1)
        XCTAssertNotNil(made.infectionRiskPercent)
        XCTAssertEqual(made.riskHours, 1)
    }
}
