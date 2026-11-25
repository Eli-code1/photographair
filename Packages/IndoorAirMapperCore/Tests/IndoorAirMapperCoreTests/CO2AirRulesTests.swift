import XCTest
@testable import IndoorAirMapperCore

/// Every curve here is made up from known numbers, and the fit must find them again.
final class CO2AirRulesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"

    private func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
    }

    /// Readings each minute from a known room; the room isn't at outdoor air when they begin.
    private func minutes(count: Int, first: Double, volume: Double, people: [(Double, Int)], exhalation: Double, air: Double) throws -> [CO2SessionMinute] {
        let end = Double(count - 1) / 60
        let times = (0..<count).map { Double($0) / 60 }
        let occupancy = try Caimira.IntPiecewiseConstant(transitionTimes: people.map(\.0) + [end], values: people.map(\.1))
        let model = try Caimira.CO2DataModel(volume: volume, occupancy: occupancy, ventilationTransitionTimes: [0, end],
                                             times: times, concentrations: times.map { _ in 0 }, startConcentration: first)
        let curve = model.predicted(exhalationRate: exhalation, airChanges: [air])
        return curve.enumerated().map { index, ppm in
            let time = start.addingTimeInterval(Double(index) * 60)
            return CO2SessionMinute(index: index, start: time, reading: CO2Reading(time: time, co2PPM: Int(ppm.rounded()), temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .live), flags: [])
        }
    }

    func testAMeasuredStartIsFoundFromARoomNotAtOutdoorAir() throws {
        let readings = try minutes(count: 180, first: 900, volume: 75, people: [(0, 3), (1.5, 0)], exhalation: 0.6, air: 1.5)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: start.addingTimeInterval(5400), people: 0)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 75)
        XCTAssertEqual(estimate.airChangesPerHour[0], 1.5, accuracy: 0.05)
        XCTAssertEqual(estimate.exhalationRate, 0.6, accuracy: 0.03)
        XCTAssertEqual(estimate.litersPerSecond[0], 1.5 / 3600 * 75 * 1000, accuracy: 1.5)
        XCTAssertTrue(estimate.fitsTheReadings)
        XCTAssertEqual(estimate.exposedPeople, 2)
        XCTAssertGreaterThan(try XCTUnwrap(estimate.infectionRiskPercent), 0)
    }

    /// The owner's iPad test of build 77: one person at the start, gone within the first minutes, which
    /// settle and aren't used. "Add at least one person" was wrong: someone was there, and the fall
    /// of the CO2 after they left is the plainest measure of fresh air there is.
    func testSomeoneWhoLeftBeforeTheKeptMinutesStillGivesTheFreshAir() throws {
        var readings = try minutes(count: 90, first: 1400, volume: 60, people: [(0, 0)], exhalation: 0.5, air: 1.5)
        for index in 0..<5 { readings[index].flags = [.settling] }
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 1), .init(at: start.addingTimeInterval(120), people: 0)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 60)
        XCTAssertEqual(estimate.airChangesPerHour[0], 1.5, accuracy: 0.1)
        XCTAssertNil(estimate.infectionRiskPercent, "nobody shared the air in the minutes it used")
    }

    func testNobodyAtAllIsStillRefused() throws {
        let readings = try minutes(count: 90, first: 1400, volume: 60, people: [(0, 0)], exhalation: 0.5, air: 1.5)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 0)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .noPeople)
        }
    }

    func testFlaggedMinutesAreLeftOut() throws {
        // People leave halfway: a rise with the same people all along is refused now, and this test is about the flags.
        var readings = try minutes(count: 120, first: 500, volume: 60, people: [(0, 6), (1, 0)], exhalation: 0.5, air: 2)
        for index in 0..<5 { readings[index].flags = [.settling] }
        readings[50].reading?.co2PPM = 4000
        readings[50].flags = [.breath]
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 6), .init(at: start.addingTimeInterval(3600), people: 0)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 60)
        XCTAssertEqual(estimate.readingsUsed, 114)
        XCTAssertEqual(estimate.airChangesPerHour[0], 2, accuracy: 0.15)
    }

    func testARefusalNamesWhatIsMissing() throws {
        let readings = try minutes(count: 60, first: 700, volume: 60, people: [(0, 2)], exhalation: 0.5, air: 2)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: nil)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .noRoomSize)
        }
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: Array(readings.prefix(10)), air: air, volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .tooFewReadings)
        }
        let nobody = CO2SessionAir(peopleChanges: [.init(at: start, people: 0)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: readings, air: nobody, volumeCubicMeters: 60)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .noPeople)
        }
    }

    /// Audit SENS-4: the fresh air method reads one reading a minute. A sensor left at 5 minutes (its setup failed)
    /// had every pair of readings called a gap, and the reason shown had nothing to do with the cause.
    func testASensorThatLogsLessOftenThanEveryMinuteGetsItsOwnReason() throws {
        let readings = try minutes(count: 180, first: 900, volume: 75, people: [(0, 3), (1.5, 0)], exhalation: 0.6, air: 1.5)
        XCTAssertEqual(CO2AirRules.whyNot(minutes: readings, volumeCubicMeters: 75, sensorIntervalSeconds: 300), .sensorInterval)
        XCTAssertNil(CO2AirRules.whyNot(minutes: readings, volumeCubicMeters: 75, sensorIntervalSeconds: 60))
        XCTAssertNil(CO2AirRules.whyNot(minutes: readings, volumeCubicMeters: 75, sensorIntervalSeconds: nil), "an unknown interval counts as a minute, as everywhere")
        var slow = session()
        slow.sensorIntervalSeconds = 300
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: start.addingTimeInterval(90 * 60), people: 0)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: slow, minutes: readings, air: air, volumeCubicMeters: 75)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .sensorInterval)
        }
        let line = CO2SessionText.whyNotLine(.sensorInterval, minutes: readings)
        XCTAssertEqual(line, CO2SessionText.whyNotSensorInterval)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.whyNotSensorInterval))
        XCTAssertEqual(CO2SessionText.refusalLine(.sensorInterval), CO2SessionText.whyNotSensorInterval)
    }

    /// Review of task 93, F3: the interval recorded at Start can be the sensor's old one (an announcement lags a setup),
    /// so the log's own spacing decides when there is a log.
    func testTheLogsSpacingDecidesOverTheRecordedInterval() throws {
        var readings = try minutes(count: 180, first: 900, volume: 75, people: [(0, 3), (1.5, 0)], exhalation: 0.6, air: 1.5)
        for index in readings.indices { readings[index].reading?.source = .history }
        XCTAssertNil(CO2AirRules.whyNot(minutes: readings, volumeCubicMeters: 75, sensorIntervalSeconds: 300), "a log a minute apart is a minute sensor")
        let everyFifth = readings.enumerated().map { index, minute -> CO2SessionMinute in
            var kept = minute
            if index % 5 != 0 { kept.reading = nil }
            return kept
        }
        XCTAssertEqual(CO2AirRules.whyNot(minutes: everyFifth, volumeCubicMeters: 75, sensorIntervalSeconds: nil), .sensorInterval, "a log 5 minutes apart is refused, whatever was recorded")
    }

    func testAWrongPeopleCountIsNotPassedOffAsAGoodFit() throws {
        let readings = try minutes(count: 180, first: 600, volume: 75, people: [(0, 3)], exhalation: 0.6, air: 1.5)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 300)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 75)
        XCTAssertFalse(estimate.fitsTheReadings)
        XCTAssertNil(estimate.infectionRiskPercent)
    }

    /// The risk recipe against the real package: Fixtures/caimira-co2/risk.json.
    func testTheRiskMatchesCAiMIRA() throws {
        struct Case: Decodable { var volume: Double; var airChanges: Double; var hours: Double; var exposed: Int; var probability: Double }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "risk", withExtension: "json", subdirectory: "Fixtures/caimira-co2-risk"))
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.count, 3)
        for item in cases {
            let ours = try CO2AirRules.infectionRisk(volume: item.volume, ventilationTimes: [0, item.hours], airChanges: [item.airChanges],
                                                     hours: item.hours, exposed: item.exposed)
            XCTAssertEqual(ours, item.probability, accuracy: item.probability * 0.05)
        }
    }

    func testAnOldSessionFileStillReads() throws {
        let old = #"{"schemaVersion":1,"sessions":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","roomID":"6F9619FF-8B86-D011-B42D-00C04FC964FE","sensorID":"Aranet4 12345","purpose":"spot-reading","startedAt":"2026-10-20T10:00:00Z","placement":{},"notes":""}]}"#
        let document = try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: Data(old.utf8))
        XCTAssertNil(document.sessions[0].air)
    }

    // MARK: The infection estimate's words

    func testTheRiskLineGivesABandAtEachEdge() {
        func line(_ band: String) -> String {
            "If one person here had COVID, the model gives \(band) for one other person sharing this room's air for this time."
        }
        XCTAssertEqual(CO2SessionText.riskLine(percent: 0), line("fewer than 1 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 0.999), line("fewer than 1 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 1), line("1 to 5 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 4.999), line("1 to 5 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 5), line("5 to 20 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 19.999), line("5 to 20 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 20), line("more than 20 in 100"))
        XCTAssertEqual(CO2SessionText.riskLine(percent: 100), line("more than 20 in 100"))
    }

    func testNoLineOfTheEstimateHasAPercentSignOrADash() {
        let lines = [0.5, 1, 3, 5, 12, 20, 80].map { CO2SessionText.riskLine(percent: $0) } + CO2SessionText.betaLines
            + [CO2SessionText.betaLabel, CO2SessionText.airModelFooter, CO2SessionText.aboutCaimiraLink, CO2SessionText.paperLink]
        for line in lines {
            XCTAssertFalse(line.contains("%"), line)
            XCTAssertFalse(line.contains("\u{2014}"), line)
        }
    }

    func testTheEstimateSaysNothingIsSafeOrLowRisk() {
        for percent in [0.5, 3, 12, 50.0] {
            let line = CO2SessionText.riskLine(percent: percent).lowercased()
            XCTAssertFalse(line.contains("safe"), line)
            XCTAssertFalse(line.contains("low risk"), line)
        }
    }

    func testEveryLineOfTheEstimateIsInTheWordChecks() {
        let lines = CO2SessionText.betaLines + [CO2SessionText.betaLabel, CO2SessionText.airModelFooter, CO2SessionText.aboutCaimiraLink,
                                                CO2SessionText.paperLink, CO2SessionText.riskLine(percent: 3)]
        for line in lines {
            XCTAssertTrue(CO2SessionText.allTexts.contains(line), line)
        }
    }

    func testTheLinksGoWhereTheySay() {
        XCTAssertEqual(CO2SessionText.aboutCaimiraURL.absoluteString, "https://caimira.docs.cern.ch/root/about/")
        XCTAssertEqual(CO2SessionText.paperURL.absoluteString, "https://doi.org/10.1098/rsfs.2021.0076")
    }

    // MARK: An air cleaner

    func testAnAirCleanerKeepsTheFreshAirAndGivesNoInfectionEstimate() throws {
        let readings = try minutes(count: 180, first: 900, volume: 75, people: [(0, 3), (1.5, 0)], exhalation: 0.6, air: 1.5)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: start.addingTimeInterval(5400), people: 0)], airCleanerRunning: true)
        let estimate = try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 75)
        XCTAssertEqual(estimate.airChangesPerHour[0], 1.5, accuracy: 0.05)
        XCTAssertTrue(estimate.fitsTheReadings)
        XCTAssertNil(estimate.infectionRiskPercent)
    }

    func testNoAirCleanerStillGivesTheEstimate() throws {
        let readings = try minutes(count: 180, first: 900, volume: 75, people: [(0, 3), (1.5, 0)], exhalation: 0.6, air: 1.5)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: start.addingTimeInterval(5400), people: 0)], airCleanerRunning: false)
        let estimate = try CO2AirRules.estimate(session: session(), minutes: readings, air: air, volumeCubicMeters: 75)
        XCTAssertNotNil(estimate.infectionRiskPercent)
    }

    func testAFileFromBeforeTheAirCleanerStillReads() throws {
        let old = #"{"peopleChanges":[{"at":"2027-01-15T08:00:00Z","people":2}],"airChangedAt":[]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let air = try decoder.decode(CO2SessionAir.self, from: Data(old.utf8))
        XCTAssertNil(air.airCleanerRunning)
        XCTAssertEqual(air.peopleChanges.first?.people, 2)
    }

    func testTheAirCleanerAnswerIsSavedAndReadBack() throws {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], airCleanerRunning: true)
        let back = try JSONDecoder().decode(CO2SessionAir.self, from: JSONEncoder().encode(air))
        XCTAssertEqual(back.airCleanerRunning, true)
    }

    func testTheAirCleanerWordsAndFooter() {
        XCTAssertEqual(CO2SessionText.airCleanerToggle, "An air cleaner was running")
        XCTAssertEqual(CO2SessionText.airCleanerLine, "An air cleaner removes particles but not CO2, so this number leaves out what it cleans.")
        XCTAssertEqual(CO2SessionText.airFooter, "Say who was there and when that changed. It's for a closed-off room: in an open area, the scan's size isn't all the air.")
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.airCleanerToggle))
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.airCleanerLine))
    }
}
