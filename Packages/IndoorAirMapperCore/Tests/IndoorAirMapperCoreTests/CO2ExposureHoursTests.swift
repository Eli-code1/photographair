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

    private func rated() -> AirExchangeResult {
        var result = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        result.quality = .good
        result.reasons = []
        result.ratePerHour = 2
        result.incomingAir = .outdoorLike
        return result
    }

    func testTheHoursUsedAreSavedBesideTheEstimate() {
        let made = CO2AirExchange.withRisk(rated(), air: air([(0, 6), (60, 0)]), volumeCubicMeters: 100, hours: 1)
        XCTAssertNotNil(made.infectionRiskPercent)
        XCTAssertEqual(made.riskHours, 1)
    }

    /// Review 2's note: the hours stand beside a percent only. An estimate that couldn't be worked out (here hours
    /// that are no number) saves no hours, as EXPORT-FORMAT.md says.
    func testNoHoursAreSavedWithoutAnEstimate() {
        let made = CO2AirExchange.withRisk(rated(), air: air([(0, 6), (60, 0)]), volumeCubicMeters: 100, hours: .nan)
        XCTAssertNil(made.infectionRiskPercent)
        XCTAssertEqual(made.riskLeftOut, .noRate)
        XCTAssertNil(made.riskHours)
    }

    // MARK: Morning and afternoon visits (the brief of review 2)

    /// The form records a visit as a row with people and the row where the count drops to 0, so two visits are four
    /// rows: people 9 to 10, nobody until 2, people 2 to 4. Every visit counts, not the first only.
    func testEveryVisitOnTheFormCounts() throws {
        let hours = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 5), (60, 0), (300, 3), (420, 0)]), minutes: minutes(481)))
        XCTAssertEqual(hours, 3, accuracy: 0.001)
        let stayed = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 5), (60, 0), (300, 3)]), minutes: minutes(481)))
        XCTAssertEqual(stayed, 1 + 3, accuracy: 0.001, "the second visit runs to the end of the reading")
        let changedCount = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 5), (30, 2), (60, 0)]), minutes: minutes(181)))
        XCTAssertEqual(changedCount, 1, accuracy: 0.001, "a change in the count is one visit")
    }

    /// A visit that ends before the first reading counts nothing.
    func testAVisitBeforeTheReadingsCountsNothing() throws {
        let readings = Array(minutes(481).dropFirst(120))
        let hours = try XCTUnwrap(CO2AirExchange.exposureHours(air: air([(0, 5), (60, 0), (300, 3), (420, 0)]), minutes: readings))
        XCTAssertEqual(hours, 2, accuracy: 0.001)
    }
}
