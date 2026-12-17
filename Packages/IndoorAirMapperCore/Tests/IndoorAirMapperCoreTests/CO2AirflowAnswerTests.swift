import XCTest
@testable import IndoorAirMapperCore

/// Build 79: the room's fresh air from its CO2 reading, on the Airflow tab of Review in 3D. Which reading
/// it comes from, and the words of its link.
final class CO2AirflowAnswerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let room = UUID()

    private func estimate(_ airChanges: [Double], fits: Bool = true) -> CO2SessionAir.Estimate {
        CO2SessionAir.Estimate(volumeCubicMeters: 75, airChangesPerHour: airChanges, litersPerSecond: airChanges.map { $0 * 20 }, exhalationRate: 0.5,
                               rootMeanSquarePPM: 10, readingsUsed: 100, fitsTheReadings: fits, infectionRiskPercent: nil, exposedPeople: 1, modelVersion: "test")
    }

    /// A reading `hoursIn` after `start`, `minutes` long, stopped unless it's still running.
    private func reading(hoursIn: Double, minutes: Double = 60, running: Bool = false, answer: CO2SessionAir.Estimate? = nil) -> CO2Session {
        let begin = start.addingTimeInterval(hoursIn * 3600)
        var session = CO2Session(roomID: room, sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: begin, placement: .notPlaced(heightMeters: nil), notes: "")
        if !running {
            session.stoppedAt = begin.addingTimeInterval(minutes * 60)
            session.logReadAt = session.stoppedAt
        }
        if let answer {
            // Task b85j: the panel follows the new answer; a CAiMIRA number that fits stands for a new rate here, one
            // that doesn't for a reading with no rate.
            var exchange = AirExchangeResult.nothing(reason: .tooShort, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
            if answer.fitsTheReadings {
                exchange.quality = .good
                exchange.reasons = []
                exchange.ratePerHour = answer.airChangesPerHour.first
            }
            session.air = CO2SessionAir(peopleChanges: [.init(at: begin, people: 2)], estimate: answer, exchange: exchange)
        }
        return session
    }

    func testQualityRanksFallsIndependentlyOfRiseConsent() throws {
        let older = reading(hoursIn: 0, answer: estimate([0.75]))
        var newer = reading(hoursIn: 2, answer: estimate([0.5]))
        newer.air?.exchange?.quality = .rough
        let air = try XCTUnwrap(newer.air)
        XCTAssertNil(air.roughAnswerButton)
        XCTAssertNil(air.roughAnswerOffered)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [newer, older])?.id, older.id)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [newer])?.id, newer.id)
        newer.air?.exchange?.method = .unknown
        XCTAssertNil(CO2AirRules.newestAnswer(in: [newer]))
        newer.air?.exchange?.method = .wholeReadingWithPeople
        XCTAssertNil(CO2AirRules.newestAnswer(in: [newer]))
    }

    func testNoReadingsGiveNoAnswer() {
        XCTAssertNil(CO2AirRules.newestAnswer(in: []))
    }

    func testReadingsWithoutAnAnswerGiveNone() {
        var asked = reading(hoursIn: 2)
        asked.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3)])
        XCTAssertNil(CO2AirRules.newestAnswer(in: [reading(hoursIn: 0), asked]))
    }

    func testTheOneAnswerIsChosen() {
        let answered = reading(hoursIn: 1, answer: estimate([2.7]))
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [reading(hoursIn: 0), answered, reading(hoursIn: 3)])?.id, answered.id)
    }

    func testOfTwoAnswersTheOneThatStoppedLastIsChosen() {
        // The long one started first but stopped last.
        let long = reading(hoursIn: 0, minutes: 600, answer: estimate([1.1]))
        let short = reading(hoursIn: 2, minutes: 60, answer: estimate([3.0]))
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [long, short])?.id, long.id)
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [short, long])?.id, long.id)
    }

    func testARunningReadingIsNeverTheAnswer() {
        let stopped = reading(hoursIn: 0, answer: estimate([2.0]))
        // Only a stopped reading can have been worked out; one that says so while running still doesn't count.
        let running = reading(hoursIn: 5, running: true, answer: estimate([4.0]))
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [stopped, running])?.id, stopped.id)
        XCTAssertNil(CO2AirRules.newestAnswer(in: [running]))
    }

    func testNumbersThatDoNotFitTheReadingsAreNoAnswer() {
        // The CO2 page says not to lean on them, so the Airflow tab keeps the last answer that fits.
        let fits = reading(hoursIn: 0, answer: estimate([2.7]))
        let off = reading(hoursIn: 3, answer: estimate([1.2], fits: false))
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [fits, off])?.id, fits.id)
        XCTAssertNil(CO2AirRules.newestAnswer(in: [off]))
    }

    func testTheLinkSaysWhereItGoes() {
        XCTAssertEqual(CO2SessionText.viewReading, "View CO2 Reading")
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.viewReading))
    }

    func testAnAnswerOfNoFreshAirIsTheHeadlineAlone() {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], estimate: estimate([0]))
        let lines = CO2SessionText.airAnswerLines(air: air, minutes: [], timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(lines, [CO2AirAnswerLine(headline: "About 0.0 air changes an hour", detail: nil)])
    }

    /// Review of task 92, M1: the room's size can change without a new scan (the volume rule changed), so the stale
    /// line says what is known.
    func testTheStaleSizeLineSaysTheSizeChangedNotThatTheRoomWasScanned() {
        XCTAssertEqual(CO2SessionText.airStaleRoomSize, "The room's size has changed since this was worked out, so tap \(CO2SessionText.workOutAir) to update it.")
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.airStaleRoomSize))
    }
}
