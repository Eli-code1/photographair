import XCTest
@testable import IndoorAirMapperCore

/// Task 97, the owner's choice "Separate visits": each visit on the form is its own time in the room for CAiMIRA, so the air
/// clears between a morning and an afternoon visit. `riskHours` stays the sum of the visits.
final class CO2RiskVisitsTests: XCTestCase {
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

    private func rated() -> AirExchangeResult {
        var result = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        result.quality = .good
        result.reasons = []
        result.ratePerHour = 2
        result.incomingAir = .outdoorLike
        return result
    }

    func testTheVisitsAreTheFormsStretchesWithPeopleFromTheFirstArrival() {
        let visits = CO2AirExchange.visits(air: air([(0, 0), (30, 6), (90, 0), (330, 3), (450, 0)]), minutes: minutes(481))
        XCTAssertEqual(visits, [.init(start: 0, end: 1), .init(start: 5, end: 7)])
        let changedCount = CO2AirExchange.visits(air: air([(0, 5), (30, 2), (60, 0)]), minutes: minutes(181))
        XCTAssertEqual(changedCount, [.init(start: 0, end: 1)], "a change in the count is one visit")
        let stayed = CO2AirExchange.visits(air: air([(0, 5), (60, 0), (300, 3)]), minutes: minutes(481))
        XCTAssertEqual(stayed, [.init(start: 0, end: 1), .init(start: 5, end: 8)], "the last visit runs to the end of the readings")
        let early = CO2AirExchange.visits(air: air([(0, 5), (60, 0), (300, 3), (420, 0)]), minutes: Array(minutes(481).dropFirst(120)))
        XCTAssertEqual(early, [.init(start: 0, end: 2)], "a visit before the readings counts nothing")
        XCTAssertEqual(CO2AirExchange.visits(air: air([(0, 0)]), minutes: minutes(60)), [])
        // Review of task 97, L3: a visit that began before the first reading starts at it; one after the last counts nothing.
        let clipped = CO2AirExchange.visits(air: air([(0, 5), (180, 0)]), minutes: Array(minutes(481).dropFirst(120)))
        XCTAssertEqual(clipped, [.init(start: 0, end: 1)])
        let after = CO2AirExchange.visits(air: air([(0, 5), (60, 0), (600, 3), (660, 0)]), minutes: minutes(481))
        XCTAssertEqual(after, [.init(start: 0, end: 1)])
    }

    /// A morning hour and two afternoon hours, four empty hours between: the air clears in the gap, so the estimate is
    /// lower than for three hours in one stretch. Both count 3 hours.
    func testTwoVisitsWithAGapGiveALowerRiskThanOneStretchOfTheSameHours() throws {
        let split = CO2AirExchange.withRisk(rated(), air: air([(0, 6), (60, 0), (300, 6), (420, 0)]), volumeCubicMeters: 100, minutes: minutes(481))
        let joined = CO2AirExchange.withRisk(rated(), air: air([(0, 6), (180, 0)]), volumeCubicMeters: 100, minutes: minutes(481))
        XCTAssertEqual(try XCTUnwrap(split.riskHours), 3, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(joined.riskHours), 3, accuracy: 1e-9)
        let apart = try XCTUnwrap(split.infectionRiskPercent)
        let together = try XCTUnwrap(joined.infectionRiskPercent)
        XCTAssertLessThan(apart, together)
        print(String(format: "T97 two visits %.4f percent against one stretch %.4f percent", apart, together))
    }

    /// One visit is exactly today's number: one stretch from 0 for its hours, the rate over the same stretch.
    func testOneVisitGivesExactlyTodaysNumber() throws {
        let made = CO2AirExchange.withRisk(rated(), air: air([(0, 6), (60, 0)]), volumeCubicMeters: 100, minutes: minutes(181))
        let today = try CO2AirRules.infectionRisk(volume: 100, ventilationTimes: [0, 1], airChanges: [2], hours: 1, exposed: 5)
        XCTAssertEqual(made.infectionRiskPercent, today)
        XCTAssertEqual(made.riskHours, 1)
    }

    /// The same through the answers Work Out saves.
    func testTheAnswersGetTheVisitsToo() throws {
        let answers = CO2AirAnswers(firm: rated(), rise: nil)
        let made = CO2AirExchange.withRisk(answers, air: air([(0, 6), (60, 0), (300, 6), (420, 0)]), volumeCubicMeters: 100, minutes: minutes(481))
        let single = CO2AirExchange.withRisk(rated(), air: air([(0, 6), (60, 0), (300, 6), (420, 0)]), volumeCubicMeters: 100, minutes: minutes(481))
        XCTAssertEqual(made.firm.infectionRiskPercent, single.infectionRiskPercent)
    }

    /// Nobody on the form: no estimate, and it says nobody was in the room.
    func testNoVisitLeavesTheEstimateOut() {
        let made = CO2AirExchange.withRisk(rated(), air: air([(0, 0)]), volumeCubicMeters: 100, minutes: minutes(181))
        XCTAssertEqual(made.riskLeftOut, .nobodyInTheRoom)
        XCTAssertNil(made.riskHours)
    }

    /// Review of task 97, M1: 5 people from 0 to 60 minutes, readings from minute 120. Nobody was in the room during any
    /// reading, so there is no estimate, never the whole reading as one stretch with them in it.
    func testPeopleWhoLeftBeforeTheReadingsGiveNoEstimate() {
        let made = CO2AirExchange.withRisk(rated(), air: air([(0, 5), (60, 0)]), volumeCubicMeters: 100, minutes: Array(minutes(481).dropFirst(120)))
        XCTAssertNil(made.infectionRiskPercent)
        XCTAssertNil(made.riskHours)
        XCTAssertEqual(made.riskLeftOut, .nobodyInTheRoom)
    }

    /// The reasons that come first still do: with house air the estimate says so, as before.
    func testAnEarlierReasonStillComesFirst() {
        var house = rated()
        house.incomingAir = .houseAir
        let made = CO2AirExchange.withRisk(house, air: air([(0, 5), (60, 0)]), volumeCubicMeters: 100, minutes: Array(minutes(481).dropFirst(120)))
        XCTAssertEqual(made.riskLeftOut, .houseAir)
    }
}
