import XCTest
@testable import IndoorAirMapperCore

/// Task b85j, fix round 2: the re-review's N1, N2, N5 and N7, and the correlated noise rule. Made-up readings only.
final class AirExchangeFixRound2Tests: XCTestCase {
    private let origin = AirExchangeSyntheticReadings.origin

    // MARK: N1: a reading worked out before this build

    /// A sessions file as build 82 wrote it: a reading worked out by the CAiMIRA fit (its number fits, with an
    /// infection estimate), no `exchange`. After this build it shows no CAiMIRA number, no doubt, no estimate:
    /// one line to work it out again, on the page and the row, and the Airflow panel skips it.
    func testAReadingFromBuild82AsksToBeWorkedOutAgain() throws {
        let build82 = """
        {"schemaVersion":1,"sessions":[{"id":"6C1D7B9E-2D4B-4E0C-9C7F-3B1A2B3C4D5E","roomID":"0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0",
         "sensorID":"Aranet4 12345","purpose":"spot-reading","startedAt":"2026-11-06T14:51:00Z","stoppedAt":"2026-11-06T16:58:00Z",
         "logReadAt":"2026-11-06T16:59:00Z","placement":{"heightMeters":1.1},"notes":"","sensorIntervalSeconds":60,
         "air":{"peopleChanges":[{"at":"2026-11-06T14:51:00Z","people":1},{"at":"2026-11-06T14:56:00Z","people":0,"timeSource":"fallAnswer"}],
                "airChangedAt":[],"airCleanerRunning":false,
                "estimate":{"volumeCubicMeters":40,"airChangesPerHour":[0.1],"litersPerSecond":[1.1],"exhalationRate":0,"rootMeanSquarePPM":9,
                            "readingsUsed":120,"fitsTheReadings":true,"infectionRiskPercent":2.4,"exposedPeople":1,"modelVersion":"CAiMIRA 4.19.0"}}}]}
        """
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(build82.utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        let session = try XCTUnwrap(try CO2SessionsFile.load(from: folder).first)
        let air = try XCTUnwrap(session.air)
        XCTAssertNotNil(air.estimate, "the saved CAiMIRA fit stays for the export")
        XCTAssertNil(air.exchange)
        XCTAssertEqual(AirExchangeText.choice(for: air), .legacy)
        XCTAssertEqual(AirExchangeText.legacyLine, "Tap Work Out the Air Exchange to see this reading's answer.")
        XCTAssertEqual(CO2SessionText.pastRowAirLine(session, whyNot: nil), AirExchangeText.legacyRowLine)
        XCTAssertNil(CO2AirExchange.riskPercent(of: air), "no estimate from CAiMIRA's rate")
        XCTAssertNil(CO2AirRules.newestAnswer(in: [session]), "the Airflow panel skips it")
        XCTAssertNil(AirExchangeText.panelAnswer(for: air))
    }

    // MARK: N7: the Airflow panel shows only a new answer

    func testThePanelShowsOnlyANewAnswer() {
        var good = AirExchangeResult.nothing(reason: .noFallReadings, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        good.quality = .good
        good.reasons = []
        good.ratePerHour = 0.3
        XCTAssertEqual(AirExchangeText.panelAnswer(for: CO2SessionAir(peopleChanges: [], exchange: good)), good)
        let none = AirExchangeResult.nothing(reason: .tooShort, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
        XCTAssertNil(AirExchangeText.panelAnswer(for: CO2SessionAir(peopleChanges: [], exchange: none)))
        XCTAssertNil(AirExchangeText.panelAnswer(for: CO2SessionAir(peopleChanges: [])))
    }

    // MARK: N2: someone stayed, and their breathing isn't known

    private func stayed(volume: Double, rate: Double, house: Double, breathing: Double, seed: UInt64) -> AirExchangeResult {
        let level = house + breathing * 3.6e6 / (volume * rate)
        var synthetic = AirExchangeSyntheticReadings(seed: seed)
        let readings = synthetic.readings(minutes: Int(max(240, 2.5 / rate * 60)), clean: AirExchangeSyntheticReadings.fall(background: level, rate: rate, excess: 500))
        let room = AirExchangeScreening.Room(volumeCubicMeters: volume, people: 2, monitorNearPeople: false)
        return AirExchangeMethod.estimate(readings: readings, emptyFrom: origin, emptyUntil: nil, room: room, peopleDuringFall: 1)
    }

    /// The re-review's child: 40 m3, 0.5 an hour, house air at 800 ppm, 0.002 L/s. An adult's breath at rest
    /// would make the incoming air 503 ppm, "outdoor-like". Across the breathing people can have (0.002 to
    /// 0.0053 L/s) it runs from about 206 to 800 ppm, so it can't be told: no line, no estimate.
    func testAChildWhoStayedLeavesTheIncomingAirUnclear() {
        let result = stayed(volume: 40, rate: 0.5, house: 800, breathing: 0.002, seed: 41)
        XCTAssertTrue(result.hasRate)
        XCTAssertEqual(result.incomingAir, .unclear)
        XCTAssertNil(AirExchangeText.incomingLine(result))
        XCTAssertNotNil(result.incomingAirSpanPPM)
        let risked = CO2AirExchange.withRisk(result, air: CO2SessionAir(peopleChanges: [.init(at: origin, people: 2), .init(at: origin, people: 1)]), volumeCubicMeters: 40)
        XCTAssertNil(risked.infectionRiskPercent)
        XCTAssertEqual(risked.riskLeftOut, .incomingAirUnclear)
    }

    /// The re-review's sleeper: 30 m3, 0.3 an hour, house air at 880, 0.0027 L/s. 500 ppm at an adult's rate at
    /// rest; the span straddles the band.
    func testASleeperWhoStayedLeavesTheIncomingAirUnclear() {
        let result = stayed(volume: 30, rate: 0.3, house: 880, breathing: 0.0027, seed: 42)
        XCTAssertNotEqual(result.incomingAir, .outdoorLike)
        XCTAssertNil(AirExchangeText.incomingLine(result))
    }

    /// A big room that airs out fast, one person stayed: their breath is small beside the fall, so whatever they
    /// breathe the incoming air is outdoor-like.
    func testOnePersonInABigWellAiredRoomStillGivesOutdoorAir() {
        let result = stayed(volume: 144, rate: 2, house: 420, breathing: PersilyGeneration.adultAtHome, seed: 43)
        XCTAssertEqual(result.incomingAir, .outdoorLike, "\(String(describing: result.incomingAirSpanPPM))")
    }

    /// Someone stayed in a closed house: whatever they breathe, the incoming air is well above outdoor air.
    func testSomeoneWhoStayedInAClosedHouseIsHouseAir() {
        let result = stayed(volume: 40, rate: 1, house: 900, breathing: PersilyGeneration.adultAtHome, seed: 44)
        XCTAssertEqual(result.incomingAir, .houseAir, "\(String(describing: result.incomingAirSpanPPM))")
        XCTAssertNotNil(AirExchangeText.incomingLine(result))
    }

    func testTheBreathingSpanIsPersilys() {
        XCTAssertEqual(PersilyGeneration.lowestPerson, 0.002)
        XCTAssertEqual(PersilyGeneration.manLightActivity, 0.0053)
    }

    // MARK: N5: the reasons' words

    func testTheReasonsSayWhatToDoFirstWithFewerColons() {
        func line(_ reason: AirExchangeResult.Reason) -> String? {
            var none = AirExchangeResult.nothing(reason: reason, setAsides: [], monitorNearPeople: false, settleSkipMinutes: 30)
            none.reasons = [reason]
            return AirExchangeText.whyNoRate(none)
        }
        XCTAssertEqual(line(.tooLittleChange), "CO2 fell by less than 100 ppm. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left.")
        XCTAssertEqual(line(.tooShort), "Keep reading for at least an hour and a half after people leave next time, so the app can tell how fast the air changes.")
        for reason in AirExchangeResult.Reason.allCases {
            let text = line(reason) ?? ""
            XCTAssertFalse(text.contains(":"), "\(reason): \(text)")
            XCTAssertFalse(text.contains("everyone left"), "\(reason): \(text)")
            // Audit SENS-2, the owner's choice (2026-11-25): the one reason that asks about people, when the rise was far
            // too big for the people named. No other reason suggests more people.
            if reason != .morePeopleLikely { XCTAssertFalse(text.contains("more people"), "\(reason): \(text)") }
            XCTAssertLessThanOrEqual(text.count, 150, "\(reason): one line in the list where it can")
        }
    }

    // MARK: Correlated noise: the range widens by the effective count

    /// Noise that carries 50 percent from one minute to the next: the fit finds the five-minute residuals
    /// correlated, saves it, and widens the range over the same readings fitted as if independent.
    func testCorrelatedResidualsWidenTheRange() throws {
        var synthetic = AirExchangeSyntheticReadings(seed: 45, correlation: 0.5)
        let readings = synthetic.readings(minutes: 391, clean: AirExchangeSyntheticReadings.fall(background: 880, rate: 0.25, excess: 400))
        let room = AirExchangeScreening.Room(volumeCubicMeters: 40, people: 1, monitorNearPeople: false)
        let widened = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(-1800), emptyUntil: nil, room: room)
        let narrow = AirExchangeMethod.estimate(readings: readings, emptyFrom: origin.addingTimeInterval(-1800), emptyUntil: nil, room: room,
                                                widensForCorrelation: false)
        let correlation = try XCTUnwrap(widened.fit?.residualCorrelation)
        XCTAssertGreaterThan(correlation, 0)
        XCTAssertLessThanOrEqual(correlation, 0.9)
        let wide = try XCTUnwrap(widened.rateRange), tight = try XCTUnwrap(narrow.rateRange)
        XCTAssertGreaterThan(wide.upperBound - wide.lowerBound, tight.upperBound - tight.lowerBound)
        XCTAssertEqual(widened.ratePerHour, narrow.ratePerHour, "the rate itself doesn't move")
        XCTAssertTrue(AirExchangeText.diagnosticsRows(widened, caimira: nil).contains { $0.label == "Residual correlation" })
    }

    /// The bias correction and the clamp: never narrower than independent, never past 0.9.
    func testTheCorrelationIsClamped() {
        XCTAssertEqual(FreeBackgroundDecayFit.correctedCorrelation(rho: -0.5, points: 30), 0)
        XCTAssertEqual(FreeBackgroundDecayFit.correctedCorrelation(rho: 0.95, points: 30), 0.9)
        let expected: Double = 0.3 + 1.9 / 38
        XCTAssertEqual(FreeBackgroundDecayFit.correctedCorrelation(rho: 0.3, points: 38), expected, accuracy: 1e-12)
        let step: Double = 1.0 / 12
        let even: [Double] = [0, step, 2 * step, 3 * step, 4 * step, 5 * step]
        let alternating: [Double] = [1, 1, 1, -1, -1, -1]
        XCTAssertEqual(FreeBackgroundDecayFit.lagOneCorrelation(residuals: alternating, hours: even), 3.0 / 6, accuracy: 1e-12)
        // A gap breaks the run: the pair across it doesn't count.
        let gapped: [Double] = [0, step, 1, 1 + step]
        let pairs: [Double] = [1, 1, -1, -1]
        XCTAssertEqual(FreeBackgroundDecayFit.lagOneCorrelation(residuals: pairs, hours: gapped), 2.0 / 4, accuracy: 1e-12)
    }
}
