import XCTest
@testable import IndoorAirMapperCore

/// Build 84 (the owner asked why it can't): a running reading stops by itself at its last safe date, when the
/// sensor's log is full and would start writing over the reading's first minutes.
final class CO2SensorLimitStopTests: ProjectStoreTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
    private let utc = TimeZone(identifier: "UTC")!
    private let sensor = "Aranet4 12345"

    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    private func session(startMinute: Double = 0, interval: Int? = 60, sensor: String? = nil, stoppedAt: Double? = nil) -> CO2Session {
        var made = CO2Session(roomID: UUID(), sensorID: sensor ?? self.sensor, purpose: .spotReading, startedAt: at(startMinute),
                              placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: interval)
        made.stoppedAt = stoppedAt.map { at($0) }
        return made
    }

    private func reading(_ minute: Int, for session: CO2Session) -> CO2Reading {
        var made = CO2Reading(time: session.startedAt.addingTimeInterval(Double(minute * 60)), co2PPM: 600 + minute % 7, temperatureCelsius: 21 + Double(minute % 2) * 0.1,
                              humidityPercent: 40, pressureHPa: 1000, sensorID: session.sensorID, source: .live)
        made.session = .session(session.id)
        return made
    }

    // MARK: The rule

    func testARunningReadingPastItsDateStopsAtTheDateNotNow() {
        let reading = session()
        let days = at(5040 + 3 * 24 * 60)
        let outcome = CO2SensorLimitStop.apply([reading], readings: [], now: days)
        XCTAssertEqual(outcome.stopped, [reading.id])
        XCTAssertEqual(outcome.sessions.first?.stoppedAt, at(5040), "at its last safe date, not when the app opened days later")
        XCTAssertEqual(outcome.sessions.first?.stoppedBySensorLimit, true)
        XCTAssertEqual(outcome.sessions.first?.isWaitingForLog, true, "it waits for its log like any stopped reading")
    }

    func testItStopsRightAtTheDateAndNotASecondBefore() {
        let reading = session()
        XCTAssertTrue(CO2SensorLimitStop.apply([reading], readings: [], now: at(5040)).stopped == [reading.id])
        XCTAssertTrue(CO2SensorLimitStop.apply([reading], readings: [], now: at(5040).addingTimeInterval(-1)).stopped.isEmpty)
        XCTAssertFalse(CO2SensorLimitStop.isDue(reading, now: at(5040).addingTimeInterval(-1)))
        XCTAssertTrue(CO2SensorLimitStop.isDue(reading, now: at(5040)))
    }

    func testAReadingStoppedByHandIsNeverTouched() {
        let byHand = session(stoppedAt: 200)
        let outcome = CO2SensorLimitStop.apply([byHand], readings: [], now: at(20_000))
        XCTAssertEqual(outcome.sessions, [byHand])
        XCTAssertTrue(outcome.stopped.isEmpty)
        XCTAssertNil(outcome.sessions.first?.stoppedBySensorLimit)
    }

    func testTwoReadingsOnOneSensorEachStopAtTheirOwnDate() {
        // Builds before the one-sensor rule could leave two running on one sensor.
        let first = session(startMinute: 0)
        let second = session(startMinute: 1000)
        let early = CO2SensorLimitStop.apply([first, second], readings: [], now: at(5100))
        XCTAssertEqual(early.stopped, [first.id])
        XCTAssertEqual(early.sessions[1], second, "the later one has time left")
        let late = CO2SensorLimitStop.apply(early.sessions, readings: [], now: at(9000))
        XCTAssertEqual(late.stopped, [second.id])
        XCTAssertEqual(late.sessions.map(\.stoppedAt), [at(5040), at(6040)])
    }

    func testAClockThatWentBackStopsNothing() {
        let reading = session(startMinute: 100)
        let outcome = CO2SensorLimitStop.apply([reading], readings: [], now: at(0))
        XCTAssertTrue(outcome.stopped.isEmpty)
        XCTAssertEqual(outcome.sessions, [reading])
    }

    func testAnUnknownIntervalStopsEarlyRatherThanLate() {
        let unknown = session(interval: nil)
        XCTAssertEqual(CO2SensorLimitStop.apply([unknown], readings: [], now: at(6000)).sessions.first?.stoppedAt, at(5040))
        let slower = session(interval: 120)
        XCTAssertTrue(CO2SensorLimitStop.apply([slower], readings: [], now: at(6000)).stopped.isEmpty, "two minutes a reading lasts twice as long")
        XCTAssertEqual(CO2SensorLimitStop.apply([slower], readings: [], now: at(10_080)).sessions.first?.stoppedAt, at(10_080))
    }

    func testTheStoppedReadingGetsItsQualityFromItsOwnReadings() {
        let reading = session()
        // The other reading is on the same sensor, inside this one's time, in the one minute this one has none.
        let other = session(startMinute: 0)
        let readings = (0..<5040).filter { $0 != 10 }.map { self.reading($0, for: reading) } + [self.reading(10, for: other)]
        let outcome = CO2SensorLimitStop.apply([reading], readings: readings, now: at(6000))
        let quality = outcome.sessions.first?.quality
        XCTAssertEqual(quality?.minutesRun, 5040)
        XCTAssertEqual(quality?.settling, CO2SessionRules.settleMinutes)
        XCTAssertEqual(quality?.kept, 5040 - CO2SessionRules.settleMinutes - 1, "minute 10 is the other reading's, so it's a gap here")
        XCTAssertEqual(quality?.gap, 1)
    }

    func testTheNextDateIsTheEarliestRunningReadingsDate() {
        XCTAssertNil(CO2SensorLimitStop.nextDate([session(stoppedAt: 10)]))
        XCTAssertEqual(CO2SensorLimitStop.nextDate([session(startMinute: 500), session(startMinute: 100), session(startMinute: 0, stoppedAt: 10)]), at(5140))
    }

    // MARK: Saved and read back

    func testTheMarkIsSavedAndAnOlderFileLoadsWithoutIt() throws {
        var reading = session(stoppedAt: 5040)
        reading.stoppedBySensorLimit = true
        let data = try CO2SessionsFile.data([reading])
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"stoppedBySensorLimit\" : true"))
        XCTAssertEqual(try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: data).sessions.first?.stoppedBySensorLimit, true)

        let byHand = session(stoppedAt: 200)
        let plain = String(decoding: try CO2SessionsFile.data([byHand]), as: UTF8.self)
        XCTAssertFalse(plain.contains("stoppedBySensorLimit"), "absent unless it stopped by itself")
        XCTAssertNil(try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: Data(plain.utf8)).sessions.first?.stoppedBySensorLimit)
    }

    // MARK: Every room of the store

    private func write(_ sessions: [CO2Session], room: UUID, project: UUID, store: ProjectStore) async throws -> URL {
        let found = await store.roomDirectoryURL(projectID: project, roomID: room)
        let url = try XCTUnwrap(found)
        try CO2SessionsFile.save(sessions, to: url)
        return url
    }

    func testTheSweepStopsAndSavesEveryRoomsReadingPastItsDate() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "First", date: Date(timeIntervalSince1970: 0)))
        let one = try await store.createRoom(projectID: project.id, name: "One")
        let two = try await store.createRoom(projectID: project.id, name: "Two")
        let open = try await store.createRoom(projectID: project.id, name: "Open")
        let due = session(), fresh = session(startMinute: 5000), byHand = session(stoppedAt: 30)
        let oneURL = try await write([due, byHand], room: one.id, project: project.id, store: store)
        let twoURL = try await write([fresh], room: two.id, project: project.id, store: store)
        let openDue = session()
        let openURL = try await write([openDue], room: open.id, project: project.id, store: store)

        let stopped = await CO2SensorLimitStop.sweep(store: store, now: at(6000), skipping: [open.id])

        XCTAssertEqual(stopped.map(\.session.id), [due.id])
        XCTAssertEqual(stopped.first?.roomID, one.id)
        XCTAssertEqual(stopped.first?.projectID, project.id)
        let savedOne = try CO2SessionsFile.load(from: oneURL)
        XCTAssertEqual(savedOne.first { $0.id == due.id }?.stoppedAt, at(5040))
        XCTAssertEqual(savedOne.first { $0.id == due.id }?.stoppedBySensorLimit, true)
        XCTAssertEqual(savedOne.first { $0.id == byHand.id }, byHand)
        XCTAssertEqual(try CO2SessionsFile.load(from: twoURL), [fresh])
        XCTAssertEqual(try CO2SessionsFile.load(from: openURL), [openDue], "a room open on screen is its own model's to stop")
    }

    func testTheSweepLeavesAFileItCannotReadAlone() async throws {
        let store = makeStore()
        let project = try await store.createProject(ProjectDraft(name: "First", date: Date(timeIntervalSince1970: 0)))
        let broken = try await store.createRoom(projectID: project.id, name: "Broken")
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: broken.id)
        let url = try XCTUnwrap(found)
        let file = url.appendingPathComponent(CO2SessionsFile.fileName)
        try Data("not json".utf8).write(to: file)

        let stopped = await CO2SensorLimitStop.sweep(store: store, now: at(6000))

        XCTAssertTrue(stopped.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8))
    }

    // MARK: The words

    func testTheLineSaysWhenItStoppedAndWhy() {
        var reading = session(stoppedAt: 5040)
        reading.stoppedBySensorLimit = true
        XCTAssertEqual(CO2SessionText.stoppedByItselfLine(reading, timeZone: utc), "It stopped by itself on Mon, Jan 18 at 8:00 PM, when the sensor's memory was full.")
        XCTAssertNil(CO2SessionText.stoppedByItselfLine(session(stoppedAt: 5040), timeZone: utc), "stopped by hand: nothing to say")
        XCTAssertNil(CO2SessionText.stoppedByItselfLine(session(), timeZone: utc), "still running")
        XCTAssertTrue(CO2SessionText.allTexts.contains { $0.hasPrefix("It stopped by itself on ") }, "an example is in the word checks")
        XCTAssertTrue(CO2SessionText.allTexts.contains { $0.hasPrefix("It stops by itself on ") }, "an example is in the word checks")
        XCTAssertEqual(AppMessage.roomCO2Page.kind, .information)
    }

    func testTheReminderSaysItWillStopByItself() {
        let reading = session()
        let request = CO2ReminderPlan.atStart(reading, now: at(1), timeZone: utc)
        XCTAssertEqual(request?.body, "Your CO2 reading has run for 3 days and stops by itself on Mon, Jan 18 at 8:00 PM. Tap Stop near the sensor before then so nothing's lost.")
    }

    func testTheNextStepsAfterTheReminderSayWhenItStopsByItself() {
        let steps = CO2NextSteps.make(session: session(), now: at(4400), look: .canTry, timeZone: utc)
        XCTAssertEqual(steps.steps, [CO2SessionText.nextStopSoon])
        XCTAssertEqual(steps.note, "It stops by itself on Mon, Jan 18 at 8:00 PM, when the sensor's memory is full.")
    }

    /// A damaged co2-sessions.json can hold any whole number for the sensor's interval. The limit and the reminder
    /// multiplied it as a whole number, which stops the app on an overflow, and the sweep reads every room at launch.
    func testADamagedHugeSensorIntervalStillGivesADateInsteadOfStoppingTheApp() {
        let damaged = session(interval: Int.max / 1000)
        XCTAssertFalse(CO2SensorLimitStop.isDue(damaged, now: at(20_000)))
        XCTAssertTrue(CO2SensorLimitStop.apply([damaged], readings: [], now: at(20_000)).stopped.isEmpty)
        XCTAssertNotNil(CO2SensorLimitStop.nextDate([damaged]))
        XCTAssertGreaterThan(CO2LogLimit.reminderDate(for: damaged), at(20_000))
        XCTAssertNotNil(CO2LogLimit.waitingReminderDate(for: session(interval: Int.max / 1000, stoppedAt: 10), now: at(20)))
    }
}
