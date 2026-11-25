import XCTest
@testable import IndoorAirMapperCore

/// Task b103: the demo room's one finished CO2 reading, so someone without the sensor (an App Store reviewer) can see
/// the chart, the air exchange answer and the infection estimate. Made-up readings, worked out by the app's own fit.
final class DemoClassroomCO2ReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func sample() throws -> DemoCO2Reading {
        try XCTUnwrap(DemoClassroom.co2Reading(for: DemoClassroom.make(now: now), now: now))
    }

    private func ppm(_ reading: DemoCO2Reading) -> [Int] {
        reading.readings.sorted { $0.time < $1.time }.compactMap(\.co2PPM)
    }

    // MARK: The made-up curve

    func testTheCurveRisesWhilePeopleAreInAndFallsTowardOutdoorAirAfterTheyLeave() throws {
        let reading = try sample()
        let values = ppm(reading)
        XCTAssertEqual(values.count, DemoClassroom.sampleReadingMinutes, "one reading a minute")
        let left = DemoClassroom.samplePeopleLeaveMinute
        let peak = try XCTUnwrap(values.max())
        let peakMinute = try XCTUnwrap(values.firstIndex(of: peak))
        XCTAssertTrue((left - 2...left + 2).contains(peakMinute), "the peak is where the people left, at minute \(peakMinute)")
        XCTAssertLessThan(try XCTUnwrap(values.first), 460, "it starts near outdoor air")
        XCTAssertGreaterThan(peak, 1_200, "a full classroom's rise")
        XCTAssertLessThan(try XCTUnwrap(values.last), 520, "it ends close to outdoor air")
        // Rising while people are in, falling after: compared five minutes apart, past the made-up wobble.
        for minute in stride(from: 0, to: left - 5, by: 5) {
            XCTAssertLessThan(values[minute], values[minute + 5], "rising at minute \(minute)")
        }
        for minute in stride(from: left, to: values.count - 5, by: 5) {
            XCTAssertGreaterThan(values[minute], values[minute + 5], "falling at minute \(minute)")
        }
    }

    func testTheReadingIsFinishedAndEndedBeforeNowWithEveryMinuteInIt() throws {
        let reading = try sample()
        let session = reading.session
        let stop = try XCTUnwrap(session.stoppedAt)
        XCTAssertLessThan(stop, now)
        XCTAssertEqual(stop.timeIntervalSince(session.startedAt), Double(DemoClassroom.sampleReadingMinutes) * 60)
        XCTAssertNotNil(session.logReadAt, "its log is in, so nothing waits for a sensor")
        XCTAssertEqual(session.sensorIntervalSeconds, 60)
        XCTAssertEqual(session.purpose, .spotReading)
        XCTAssertFalse(session.placement.isPlaced, "not placed, so no sensor mark in Review in 3D")
        XCTAssertTrue(CO2SensorSpots.spots(from: [session]).isEmpty)
        for reading in reading.readings {
            XCTAssertEqual(reading.session, .session(session.id))
            XCTAssertGreaterThanOrEqual(reading.time, session.startedAt)
            XCTAssertLessThan(reading.time, stop)
        }
        let quality = try XCTUnwrap(session.quality)
        XCTAssertEqual(quality.minutesRun, DemoClassroom.sampleReadingMinutes)
        XCTAssertEqual(quality.flagged, 0, "nothing flagged: no breath, no stuck sensor, no gap")
    }

    // MARK: Clearly made up

    func testTheSensorIsNamedSampleSensorAndTheNotesSayItIsASample() throws {
        let reading = try sample()
        XCTAssertEqual(DemoClassroom.sampleSensorName, "Sample sensor")
        XCTAssertEqual(reading.session.sensorID, "Sample sensor")
        XCTAssertTrue(reading.readings.allSatisfy { $0.sensorID == "Sample sensor" })
        XCTAssertFalse(reading.session.sensorID.hasPrefix("Aranet4"))
        XCTAssertTrue(reading.session.notes.localizedCaseInsensitiveContains("sample"), reading.session.notes)
        XCTAssertTrue(reading.session.notes.localizedCaseInsensitiveContains("made-up"), reading.session.notes)
        XCTAssertFalse(reading.session.notes.contains("\u{2014}"), "no em dash")
    }

    // MARK: The answer, from the app's own fit

    func testTheFitGivesAFirmAnswerOfAboutTwoAirChangesAnHourWithOutdoorAirComingIn() throws {
        let air = try XCTUnwrap(try sample().session.air)
        let exchange = try XCTUnwrap(air.exchange)
        XCTAssertEqual(exchange.quality, .good, "reasons: \(exchange.reasons)")
        XCTAssertEqual(exchange.method, .fallAfterEveryoneLeft)
        XCTAssertEqual(AirExchangeText.answerKind(exchange), .firm)
        XCTAssertEqual(exchange.peopleDuringFall, 0)
        let rate = try XCTUnwrap(exchange.ratePerHour)
        XCTAssertEqual(rate, 2.0, accuracy: 0.2)
        XCTAssertEqual(exchange.incomingAir, .outdoorLike)
        XCTAssertEqual(try XCTUnwrap(exchange.volumeCubicMeters), 144, accuracy: 0.5)
        XCTAssertFalse(air.usesRoughAnswer)
        XCTAssertNil(air.roughAnswerOffered, "a firm answer, so no rough one is offered beside it")
        XCTAssertEqual(AirExchangeText.answerValue(exchange), "\(AirExchangeText.rateText(rate)) air changes an hour")
    }

    func testTheInfectionEstimateIsThereAsForARealReading() throws {
        let air = try XCTUnwrap(try sample().session.air)
        let risk = try XCTUnwrap(CO2AirExchange.riskPercent(of: air))
        XCTAssertTrue(risk.isFinite && risk > 0, "\(risk)")
        XCTAssertNil(air.exchange?.riskLeftOut)
    }

    func testThePeopleRowsAreFilledInAndTheFormMatchesTheAnswer() throws {
        let reading = try sample()
        let session = reading.session
        let air = try XCTUnwrap(session.air)
        XCTAssertEqual(air.peopleChanges.map(\.people), [DemoClassroom.samplePeople, 0])
        XCTAssertEqual(air.peopleChanges.first?.at, session.startedAt)
        XCTAssertEqual(air.peopleChanges.last?.at, session.startedAt.addingTimeInterval(Double(DemoClassroom.samplePeopleLeaveMinute) * 60))
        XCTAssertEqual(air.airCleanerRunning, false)
        XCTAssertTrue(air.airChangedAt.isEmpty)
        // The page reads the form back from what was saved: it says what the answer came from, so nothing is stale.
        let form = CO2AirForm(saved: air, prefilledAirChanges: [])
        XCTAssertFalse(form.differs(from: air, startedAt: session.startedAt))
        XCTAssertFalse(CO2AirExchange.roomSizeChanged(air: air, volumeCubicMeters: 144))
        // The row where people left sits on the fall, so the page asks no question about it.
        let minutes = CO2SessionRules.minutes(start: session.startedAt, stop: try XCTUnwrap(session.stoppedAt), sensorID: session.sensorID, readings: reading.readings)
        XCTAssertNil(form.fallToAsk(CO2ReadingCoach.fallToAsk(minutes: minutes, volumeCubicMeters: 144)))
    }

    /// Review of task 98: the clock rule guards the answer the page shows too, not only the CAiMIRA fit. The demo's
    /// reading gives a rate; the same reading with the iPad's clock moved gives none, and says why.
    func testAMovedClockGivesNoShownAnswer() throws {
        let reading = try sample()
        var session = reading.session
        let air = try XCTUnwrap(session.air)
        let minutes = CO2SessionRules.minutes(start: session.startedAt, stop: try XCTUnwrap(session.stoppedAt), sensorID: session.sensorID, readings: reading.readings)
        let form = CO2SessionAir(peopleChanges: air.peopleChanges, airChangedAt: air.airChangedAt, airChangedSources: air.airChangedSources,
                                 airCleanerRunning: air.airCleanerRunning)
        let volume = try XCTUnwrap(DemoClassroom.make(now: now).geometry.dimensions?.volumeCubicMeters)
        XCTAssertTrue(CO2AirExchange.answers(session: session, minutes: minutes, air: form, volumeCubicMeters: volume, placement: nil).firm.hasRate)
        session.clockMovedSeconds = -3_600
        let answers = CO2AirExchange.answers(session: session, minutes: minutes, air: form, volumeCubicMeters: volume, placement: nil)
        XCTAssertFalse(answers.firm.hasRate)
        XCTAssertNil(answers.firm.ratePerHour)
        XCTAssertNil(answers.rise, "no rough answer either")
        XCTAssertEqual(answers.firm.reasons, [.clockChanged])
        XCTAssertEqual(AirExchangeText.whyNoRate(answers.firm), AirExchangeText.clockChangedLine)
        // A move under a minute is no move.
        session.clockMovedSeconds = 30
        XCTAssertTrue(CO2AirExchange.answers(session: session, minutes: minutes, air: form, volumeCubicMeters: volume, placement: nil).firm.hasRate)
    }

    func testTheAnswerIsWhatWorkOutGivesForTheseReadings() throws {
        let reading = try sample()
        let session = reading.session
        let air = try XCTUnwrap(session.air)
        let minutes = CO2SessionRules.minutes(start: session.startedAt, stop: try XCTUnwrap(session.stoppedAt), sensorID: session.sensorID, readings: reading.readings)
        let form = CO2SessionAir(peopleChanges: air.peopleChanges, airChangedAt: air.airChangedAt, airChangedSources: air.airChangedSources,
                                 airCleanerRunning: air.airCleanerRunning)
        // The room's own size from its walls (144 cubic metres, as a Float sum gives it), as the CO2 page reads it.
        let volume = try XCTUnwrap(DemoClassroom.make(now: now).geometry.dimensions?.volumeCubicMeters)
        let answers = CO2AirExchange.withRisk(CO2AirExchange.answers(session: session, minutes: minutes, air: form, volumeCubicMeters: volume, placement: nil),
                                              air: form, volumeCubicMeters: volume, minutes: minutes)
        XCTAssertEqual(air.exchange, answers.firm)
        // Review 2, S2: the hours the class was in the room, as Work Out counts them, not the whole reading.
        let hours = try XCTUnwrap(air.exchange?.riskHours)
        XCTAssertEqual(hours, try XCTUnwrap(CO2AirExchange.exposureHours(air: form, minutes: minutes)), accuracy: 1e-9)
        XCTAssertLessThanOrEqual(hours, Double(DemoClassroom.samplePeopleLeaveMinute) / 60)
        // Task 97: the class is one visit, so its estimate is the one stretch it was before separate visits.
        XCTAssertEqual(CO2AirExchange.visits(air: form, minutes: minutes).count, 1)
        let rate = try XCTUnwrap(air.exchange?.ratePerHour)
        let oneStretch = try CO2AirRules.infectionRisk(volume: volume, ventilationTimes: [0, hours], airChanges: [rate], hours: hours,
                                                       exposed: DemoClassroom.samplePeople - 1)
        XCTAssertEqual(air.exchange?.infectionRiskPercent, oneStretch)
        XCTAssertEqual(air.riseAnswer, answers.rise)
        // CERN's fit for comparison, saved as Work Out saves it.
        XCTAssertTrue(air.estimate != nil || air.refusal != nil)
    }

    func testTheAirflowTabAndTheCO2PageChooseThisReading() throws {
        let session = try sample().session
        XCTAssertEqual(CO2AirRules.newestAnswer(in: [session])?.id, session.id)
        XCTAssertNotNil(AirExchangeText.panelAnswer(for: try XCTUnwrap(session.air)))
    }

    // MARK: Saved once

    func testTheSameDemoGivesTheSameReadingWithAFixedID() throws {
        let first = try sample()
        let second = try sample()
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.session.id, UUID(uuidString: "b3d13a10-0000-4000-8000-000000000050"))
        XCTAssertEqual(first.session.roomID, DemoClassroom.make(now: now).room.id)
    }

    func testARoomWithoutASizeGetsNoReading() {
        XCTAssertNil(DemoClassroom.co2Reading(for: DemoClassroom.emptyFallbackBundle(now: now), now: now))
    }

    func testAddingItTwiceKeepsOneReadingAndLeavesOtherReadingsAlone() throws {
        let reading = try sample()
        let other = CO2Session(roomID: reading.session.roomID, sensorID: "Aranet4 12345", purpose: .spotReading,
                               startedAt: now.addingTimeInterval(-86_400), placement: .notPlaced(heightMeters: nil), notes: "")
        let once = try XCTUnwrap(reading.adding(to: [other], readings: []))
        XCTAssertEqual(once.sessions.map(\.id), [other.id, reading.session.id])
        XCTAssertEqual(once.readings.count, DemoClassroom.sampleReadingMinutes)
        XCTAssertNil(reading.adding(to: once.sessions, readings: once.readings), "already there: nothing to add")
    }

    func testWritingItIntoARoomFolderTwiceWritesItOnce() throws {
        let reading = try sample()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("b103-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertTrue(try DemoClassroom.saveCO2Reading(reading, in: folder))
        XCTAssertFalse(try DemoClassroom.saveCO2Reading(reading, in: folder), "the second time writes nothing")
        let sessions = try CO2SessionsFile.load(from: folder)
        XCTAssertEqual(sessions, [reading.session])
        let readings = try CO2ReadingsFile.load(from: folder)
        XCTAssertEqual(readings.count, DemoClassroom.sampleReadingMinutes)
        XCTAssertEqual(readings.sorted { $0.time < $1.time }.compactMap(\.co2PPM), ppm(reading))
    }

    func testAFolderWhoseReadingsCannotBeReadIsNotWrittenOver() throws {
        let reading = try sample()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("b103-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let damaged = Data("not json".utf8)
        try damaged.write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))

        XCTAssertThrowsError(try DemoClassroom.saveCO2Reading(reading, in: folder))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(CO2SessionsFile.fileName)), damaged)
    }
}
