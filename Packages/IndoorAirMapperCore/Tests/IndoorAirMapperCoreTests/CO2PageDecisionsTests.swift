import XCTest
@testable import IndoorAirMapperCore

/// Build 79: the decisions the CO2 page and its model made in the app, now in the package. Each test names
/// its finding of the build 78 review.
final class CO2PageDecisionsTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
    let sensor = "Aranet4 12345"

    func session(interval: Int? = 60) -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: interval)
    }

    func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    func stopped(at minute: Double, logReadAt: Date? = nil) -> CO2Session {
        var stopped = session()
        stopped.stoppedAt = at(minute)
        stopped.logReadAt = logReadAt
        return stopped
    }

    /// The sensor's log, one reading a minute, from `from` to `to` minutes after the start.
    func log(from: Int, to: Int) -> [CO2Reading] {
        (from..<to).map { CO2Reading(time: at(Double($0)), co2PPM: 600 + $0, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history) }
    }

    // MARK: Finding 10: the chart draws again only when it changes

    func testAFinishedChartIsTheSameAtALaterClockTime() {
        let reading = stopped(at: 90)
        let marks = CO2ChartRules.marks(peopleChanges: [.init(at: at(30), people: 2)], airChangedAt: [], domain: CO2ChartRules.pastDomain(start: start, stop: at(90)))
        // Nothing in a finished chart reads the clock: an hour on, it's the chart it was.
        let now = CO2ChartRules.Redraw.finished(start: reading.startedAt, stop: at(90), marks: marks, readingsHeld: 90)
        let later = CO2ChartRules.Redraw.finished(start: reading.startedAt, stop: at(90), marks: marks, readingsHeld: 90)
        XCTAssertEqual(now, later)
        XCTAssertNotEqual(now, CO2ChartRules.Redraw.finished(start: start, stop: at(90), marks: marks, readingsHeld: 91), "one new reading draws it again")
        XCTAssertNotEqual(now, CO2ChartRules.Redraw.finished(start: start, stop: at(90), marks: [], readingsHeld: 90), "a mark taken away draws it again")
    }

    func testARunningChartIsTheSameAtALaterSecondAndNotWithANewReading() {
        let first = CO2ChartRules.Redraw.running(start: start, now: at(10), readingsHeld: 10)
        // In the first half hour the time axis holds still, so a later second is the same chart.
        XCTAssertEqual(first, CO2ChartRules.Redraw.running(start: start, now: at(10).addingTimeInterval(1), readingsHeld: 10))
        XCTAssertEqual(first, CO2ChartRules.Redraw.running(start: start, now: at(25), readingsHeld: 10))
        XCTAssertNotEqual(first, CO2ChartRules.Redraw.running(start: start, now: at(10).addingTimeInterval(1), readingsHeld: 11), "one new reading draws it again")
        // After that the axis grows with the clock, which the page asks for once a minute.
        XCTAssertNotEqual(CO2ChartRules.Redraw.running(start: start, now: at(40), readingsHeld: 40),
                          CO2ChartRules.Redraw.running(start: start, now: at(41), readingsHeld: 40))
        XCTAssertNotEqual(first, CO2ChartRules.Redraw.finished(start: start, stop: at(30), marks: [], readingsHeld: 10), "stopping draws it again")
    }

    // MARK: Finding 13: Stop waits for a read under way

    /// The sensor's one connection, as the room's model holds it: a read while another holds it is turned away.
    @MainActor final class FakeSensor {
        var heldBy: UUID?
        var stopFinished = false
        /// The stopped reading, as the model keeps it.
        var reading: CO2Session?
        var turnedAway = 0
        private var release: CheckedContinuation<Void, Never>?

        /// A finished reading's own read that started by itself, held open until `letGo`.
        func holdARead(of id: UUID) -> Task<Void, Never> {
            heldBy = id
            return Task { @MainActor in
                await withCheckedContinuation { self.release = $0 }
                self.heldBy = nil
            }
        }

        func letGo() {
            release?.resume()
            release = nil
        }

        var isHolding: Bool { release != nil }

        func download(_ log: [CO2Reading]) -> [CO2Reading]? {
            guard heldBy == nil else {
                turnedAway += 1
                return nil
            }
            return log
        }
    }

    @MainActor
    func testStopDuringAHeldReadWaitsForItThenKeepsItsOwnMinutes() async throws {
        let sensor = FakeSensor()
        let earlier = UUID()
        let held = sensor.holdARead(of: earlier)
        while !sensor.isHolding { await Task.yield() }
        sensor.reading = stopped(at: 60)
        let wholeLog = log(from: 0, to: 61)
        let readAt = at(61)
        let stop = Task { @MainActor in
            await CO2StopRead.afterReadUnderWay(held) {
                guard let download = sensor.download(wholeLog), let reading = sensor.reading else { return }
                sensor.reading = CO2LogRead.kept(reading, log: download, readAt: readAt)
            }
            sensor.stopFinished = true
        }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(sensor.stopFinished, "Stop waits while the other read holds the sensor")
        XCTAssertNil(sensor.reading?.logReadAt)
        sensor.letGo()
        await stop.value
        XCTAssertTrue(sensor.stopFinished)
        XCTAssertEqual(sensor.turnedAway, 0, "the sensor never turned Stop's read away")
        let reading = try XCTUnwrap(sensor.reading)
        XCTAssertEqual(reading.logReadAt, readAt)
        XCTAssertFalse(reading.isWaitingForLog)
        XCTAssertEqual(reading.readings(fromLog: wholeLog).count, 60, "the stopped reading keeps its own 60 minutes")
    }

    /// Why it waits: a read started alongside the held one is turned away, and the reading goes on waiting.
    @MainActor
    func testAReadThatDoesNotWaitIsTurnedAwayAndTheReadingStillWaits() async {
        let sensor = FakeSensor()
        let held = sensor.holdARead(of: UUID())
        while !sensor.isHolding { await Task.yield() }
        var reading = stopped(at: 60)
        let wholeLog = log(from: 0, to: 61)
        let readAt = at(61)
        await CO2StopRead.afterReadUnderWay(nil) {
            guard let download = sensor.download(wholeLog) else { return }
            reading = CO2LogRead.kept(reading, log: download, readAt: readAt)
        }
        XCTAssertEqual(sensor.turnedAway, 1)
        XCTAssertTrue(reading.isWaitingForLog)
        sensor.letGo()
        await held.value
    }

    func testKeepingADownloadStampsOnlyWhenItHoldsTheMinutes() {
        let reading = stopped(at: 60)
        XCTAssertNil(CO2LogRead.kept(reading, log: [], readAt: at(61)).logReadAt, "an empty download")
        let late = CO2LogRead.kept(reading, log: log(from: 20, to: 200), readAt: at(201))
        XCTAssertEqual(late.logReadAt, at(201))
        XCTAssertEqual(late.logAgedOffBefore, at(20), "the first minutes had gone")
        let gone = CO2LogRead.kept(reading, log: log(from: 70, to: 200), readAt: at(201))
        XCTAssertNil(gone.logReadAt)
        XCTAssertTrue(gone.logIsGone)
    }

    // MARK: Finding 1: the reminders

    func testTheStartsReminderComesAtTheLogsLimitWithItsOwnWords() throws {
        let reading = session()
        let request = try XCTUnwrap(CO2ReminderPlan.atStart(reading, now: at(1), timeZone: TimeZone(identifier: "UTC")!))
        XCTAssertEqual(request.fireDate, CO2LogLimit.reminderDate(for: reading))
        XCTAssertEqual(request.afterSeconds, CO2LogLimit.reminderDate(for: reading).timeIntervalSince(at(1)))
        XCTAssertEqual(request.identifier, CO2LogLimit.reminderIdentifier(for: reading))
        XCTAssertEqual(request.body, "Your CO2 reading has run for 3 days and stops by itself on Mon, Jan 18 at 8:00 PM. Tap Stop near the sensor before then so nothing's lost.")
        XCTAssertNil(CO2ReminderPlan.atStart(reading, now: CO2LogLimit.reminderDate(for: reading)), "its time has passed")
    }

    func testASensorThatLogsEveryTwoMinutesIsRemindedLater() throws {
        let reading = session(interval: 120)
        let request = try XCTUnwrap(CO2ReminderPlan.atStart(reading, now: start, timeZone: TimeZone(identifier: "UTC")!))
        XCTAssertEqual(request.fireDate, CO2LogLimit.reminderDate(for: reading))
        XCTAssertEqual(request.body, "Your CO2 reading has run for 6 days and stops by itself on Fri, Jan 22 at 8:00 AM. Tap Stop near the sensor before then so nothing's lost.")
    }

    func testAFinishedReadingWithItsLogInSchedulesNothing() {
        XCTAssertEqual(CO2ReminderPlan.afterStop(stopped(at: 60, logReadAt: at(61)), now: at(61)), .remove)
        var gone = stopped(at: 60)
        gone.logAgedOffBefore = at(70)
        XCTAssertTrue(gone.logIsGone)
        XCTAssertEqual(CO2ReminderPlan.afterStop(gone, now: at(5_100)), .remove, "every minute had gone")
    }

    func testAWaitingReadingSchedulesOnceUnderTheSameIdentifier() {
        let waiting = stopped(at: 60)
        let first = CO2ReminderPlan.afterStop(waiting, now: at(61))
        guard case .schedule(let request) = first else { return XCTFail("\(first)") }
        XCTAssertEqual(request.identifier, CO2LogLimit.reminderIdentifier(for: waiting))
        XCTAssertEqual(request.fireDate, CO2LogLimit.waitingReminderDate(for: waiting, now: at(61)))
        XCTAssertEqual(request.fireDate, CO2LogLimit.reminderDate(for: waiting), "the usual date while it's ahead")
        XCTAssertEqual(request.body, "Your CO2 reading has stopped, but its minutes are still on the sensor: open this room near the sensor so nothing's lost.")
        XCTAssertEqual(CO2ReminderPlan.afterStop(waiting, now: at(61)), first, "a second call asks for the very same reminder")
        // The system keeps one request per identifier: Start's, then the waiting one twice, leave one.
        var running = waiting
        running.stoppedAt = nil
        var pending: [String: CO2ReminderRequest] = [:]
        for step in [CO2ReminderPlan.atStart(running, now: start).map(CO2ReminderPlan.AfterStop.schedule), first, first] {
            guard case .schedule(let request)? = step else { continue }
            pending[request.identifier] = request
        }
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.values.first?.body, request.body)
    }

    func testAWaitingReadingPastTheLastSafeDateIsTooLateToRemind() {
        let waiting = stopped(at: 60)
        XCTAssertEqual(CO2ReminderPlan.afterStop(waiting, now: CO2LogLimit.lastSafeDate(for: waiting)), .tooLate)
        // Stopped after the usual date: an hour from now, never past the last safe date.
        guard case .schedule(let soon) = CO2ReminderPlan.afterStop(waiting, now: at(4_400)) else { return XCTFail() }
        XCTAssertEqual(soon.fireDate, at(4_460))
        XCTAssertEqual(soon.afterSeconds, 3600)
    }

    // MARK: Finding 20: the page asks or pushes only while the reading is on screen

    func testAStopFinishedOnAnotherReadingsPagePushesNothing() {
        let done = stopped(at: 60, logReadAt: at(61))
        var asked = 0
        let fine: (CO2Session) -> CO2AirRules.Refusal? = { _ in asked += 1; return nil }
        XCTAssertFalse(CO2AfterStopScreen.opensReading(done, pageIsOnScreen: false, whyNot: fine), "someone moved on to another reading")
        XCTAssertEqual(asked, 0, "the fit's guards aren't even asked")
        XCTAssertTrue(CO2AfterStopScreen.opensReading(done, pageIsOnScreen: true, whyNot: fine), "the reading's own page opens it")
    }

    func testOnlyAReadingThatCanGiveTheFreshAirOpensByItself() {
        XCTAssertFalse(CO2AfterStopScreen.opensReading(stopped(at: 60), pageIsOnScreen: true) { _ in nil }, "its log isn't in")
        XCTAssertFalse(CO2AfterStopScreen.opensReading(stopped(at: 60, logReadAt: at(61)), pageIsOnScreen: true) { _ in .tooFewReadings })
        XCTAssertFalse(CO2AfterStopScreen.opensReading(nil, pageIsOnScreen: true) { _ in nil }, "the reading is gone")
    }

    func testTheRemindersQuestionComesOnlyOverTheFinishedReading() {
        let id = UUID()
        XCTAssertTrue(CO2AfterStopScreen.asksAboutReminder(readingID: id, openedReading: nil, pageIsOnScreen: true), "its page")
        XCTAssertTrue(CO2AfterStopScreen.asksAboutReminder(readingID: id, openedReading: id, pageIsOnScreen: false), "the reading, opened by itself")
        XCTAssertFalse(CO2AfterStopScreen.asksAboutReminder(readingID: id, openedReading: UUID(), pageIsOnScreen: false), "another reading")
        XCTAssertFalse(CO2AfterStopScreen.asksAboutReminder(readingID: id, openedReading: nil, pageIsOnScreen: false), "somewhere else")
    }

    // MARK: Finding 8: a sessions file that won't open

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testAGoodFileOpensWithNoLine() throws {
        let directory = try folder()
        try CO2SessionsFile.save([session()], to: directory)
        let opened = CO2SessionsFile.open(in: directory, at: start)
        XCTAssertEqual(opened.sessions?.count, 1)
        XCTAssertNil(opened.line)
        XCTAssertFalse(opened.isHeld)
        XCTAssertEqual(CO2SessionsFile.open(in: try folder(), at: start).sessions, [], "no file yet is no readings")
    }

    func testADamagedFileMovesAsideAndThePageSaysSo() throws {
        let directory = try folder()
        try Data("not json".utf8).write(to: directory.appendingPathComponent(CO2SessionsFile.fileName))
        let opened = CO2SessionsFile.open(in: directory, at: start)
        XCTAssertNil(opened.sessions)
        XCTAssertEqual(opened.line, CO2SessionText.sessionsSetAside)
        XCTAssertFalse(opened.isHeld, "the next Start writes a new file")
        XCTAssertEqual(opened.setAsideAs, "co2-sessions-unreadable-20270115T080000Z.json")
        XCTAssertNotNil(opened.readError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(CO2SessionsFile.fileName).path))
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("co2-sessions-unreadable-20270115T080000Z.json"), encoding: .utf8), "not json")
    }

    /// The iPad couldn't open it just now (here the name is a folder, which can't be read as a file).
    func testAFileNotOpenedJustNowStaysAndSavingWaits() throws {
        let directory = try folder()
        let file = directory.appendingPathComponent(CO2SessionsFile.fileName)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let opened = CO2SessionsFile.open(in: directory, at: start)
        XCTAssertNil(opened.sessions)
        XCTAssertEqual(opened.line, CO2SessionText.sessionsNotOpened)
        XCTAssertTrue(opened.isHeld)
        XCTAssertNil(opened.setAsideAs)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "it stays where it is")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [CO2SessionsFile.fileName], "nothing moved aside")
    }

    func testADamagedFileThatCanNotMoveIsHeldLikeOneNotOpened() {
        struct NoMove: Error {}
        let opened = CO2SessionsFile.opening(load: { try JSONDecoder().decode([CO2Session].self, from: Data("not json".utf8)) }, setAside: { throw NoMove() })
        XCTAssertNil(opened.sessions)
        XCTAssertEqual(opened.line, CO2SessionText.sessionsNotOpened)
        XCTAssertTrue(opened.isHeld)
        XCTAssertNil(opened.setAsideAs)
        XCTAssertNotNil(opened.setAsideError)
    }
}
