import XCTest
@testable import IndoorAirMapperCore

/// The independent review of the CO2 screens (build 78). Each test names its finding.
final class CO2ReviewFindingsTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
    let utc = TimeZone(identifier: "UTC")!
    let sensor = "Aranet4 12345"

    func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: 60)
    }

    func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    func reading(_ minute: Int, _ ppm: Double) -> CO2Reading {
        CO2Reading(time: at(Double(minute)), co2PPM: Int(ppm.rounded()), temperatureCelsius: 21 + Double(minute % 2) * 0.1, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history)
    }

    func minutes(run: Int, ppm: (Int) -> Double) -> [CO2SessionMinute] {
        CO2SessionRules.minutes(start: start, stop: at(Double(run)), sensorID: sensor, readings: (0..<run).map { reading($0, ppm($0)) })
    }

    /// A small wobble that repeats, as a real sensor's readings have.
    func wobble(_ minute: Int) -> Double { [0, 4, -3, 5, -5, 2, -2][minute % 7] }

    // MARK: Finding 3: someone stayed

    /// Everyone was said to have left before the first kept minute, but CO2 follows 800 + 600e^-t.
    func testAFallThatLevelsOffHighIsDoubtedOnTheNobodyPath() throws {
        let built = minutes(run: 120) { 800 + 600 * exp(-Double(max($0 - 5, 0)) / 60) }
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: at(2), people: 0)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 75)
        XCTAssertFalse(estimate.fitsTheReadings)
    }

    func testAFallThatLevelsOffHighIsDoubtedWithSomeWobble() throws {
        let built = minutes(run: 120) { 800 + 600 * exp(-Double(max($0 - 5, 0)) / 60) + self.wobble($0) }
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: at(2), people: 0)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 75)
        XCTAssertFalse(estimate.fitsTheReadings)
    }

    /// "Everyone Left" tapped when only some left: a rise with people, then a fall that levels off high.
    /// Build 79: the fit always answers here, so the test asserts every time. Ten people, so the breathing it
    /// finds is plausible (0.45) and only the level gives the doubt: before the fix this said the fit matched.
    /// With twenty the breathing came out too low (0.22), which doubted it before the fix as well.
    func testAFinalStretchOfNobodyThatLevelsOffHighIsDoubted() throws {
        let leftAt = 50
        let built = minutes(run: 140) { minute in
            if minute < leftAt { return 500 + 1000 * (1 - exp(-Double(minute) / 30)) }
            let top = 500 + 1000 * (1 - exp(-Double(leftAt) / 30))
            return 800 + (top - 800) * exp(-Double(minute - leftAt) / 30) + self.wobble(minute)
        }
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 10), .init(at: at(Double(leftAt)), people: 0)])
        let estimate = try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 144)
        XCTAssertTrue(CO2AirRules.plausibleExhalation.contains(estimate.exhalationRate), "breathing \(estimate.exhalationRate)")
        XCTAssertFalse(estimate.fitsTheReadings)
        XCTAssertEqual(try XCTUnwrap(estimate.levelsOffAtPPM), 800, accuracy: 10)
        XCTAssertNil(estimate.infectionRiskPercent)
    }

    // MARK: Finding 4: a stretch with too few readings

    func testARowThatMakesAShortStretchGetsNoNumber() {
        let built = minutes(run: 90) { 600 + min(Double($0), 60) * 12 - max(Double($0) - 60, 0) * 15 }
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 20), .init(at: at(60), people: 0)], airChangedAt: [at(8)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: built, air: air, volumeCubicMeters: 144))
    }

    // MARK: Finding 7: two rows at one time

    func testTwoPeopleRowsAtOneTimeDoNotThrowAndTheLastCounts() throws {
        let built = minutes(run: 90) { minute in minute < 60 ? 500 + Double(minute) * 12 : 1220 - Double(minute - 60) * 15 }
        let one = CO2SessionAir(peopleChanges: [.init(at: start, people: 20), .init(at: at(60), people: 5), .init(at: at(60), people: 0)])
        let two = CO2SessionAir(peopleChanges: [.init(at: start, people: 20), .init(at: at(60), people: 0)])
        do {
            let a = try CO2AirRules.estimate(session: session(), minutes: built, air: one, volumeCubicMeters: 144)
            let b = try CO2AirRules.estimate(session: session(), minutes: built, air: two, volumeCubicMeters: 144)
            XCTAssertEqual(a.airChangesPerHour, b.airChangesPerHour)
        } catch let refusal as CO2AirRules.Refusal {
            XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: built, air: two, volumeCubicMeters: 144)) { error in
                XCTAssertEqual(error as? CO2AirRules.Refusal, refusal)
            }
        }
    }

    // MARK: Finding 2: prefill only a real change

    private func entry(_ minute: Double, _ target: OpeningLogTarget, from: String?, to: String, kind: SurfaceKind? = .door) -> OpeningStateLogEntry {
        .change(target: target, targetName: "Door 1", surfaceKind: kind, from: from, to: to, occurredAt: at(minute), recordedAt: at(minute), source: .user)
    }

    func testTheRoomFormsAnswersAreNeverPrefilled() {
        let log = OpeningStateLog(roomID: UUID(), entries: [
            entry(10, .allDoors, from: "closed", to: "open", kind: nil),
            entry(20, .allWindows, from: "closed", to: "open", kind: nil),
            entry(30, .hvacRunning, from: "off", to: "on", kind: nil),
        ])
        XCTAssertEqual(CO2AirPrefill.airChanges(log: log, start: start, stop: at(60)), [])
    }

    func testOneDoorsOwnChangeIsPrefilled() {
        let door = OpeningLogTarget.surface(UUID())
        let log = OpeningStateLog(roomID: UUID(), entries: [entry(10, door, from: "closed", to: "open")])
        XCTAssertEqual(CO2AirPrefill.airChanges(log: log, start: start, stop: at(60)), [at(10)])
    }

    func testDoesNotOpenToClosedIsNotAChangeOfTheAir() {
        let door = OpeningLogTarget.surface(UUID())
        let log = OpeningStateLog(roomID: UUID(), entries: [entry(10, door, from: "doesNotOpen", to: "closed")])
        XCTAssertEqual(CO2AirPrefill.airChanges(log: log, start: start, stop: at(60)), [])
    }

    // MARK: Low 11: day ticks across a clock change

    func testDayTicksStepByTheCalendarAcrossTheClockChange() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let first = calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 15))!
        let last = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 15))!
        let ticks = CO2ChartRules.tickTimes(domain: first...last, calendar: calendar)
        XCTAssertEqual(ticks.map { calendar.component(.day, from: $0) }, [31, 1, 2, 3])
        XCTAssertEqual(ticks.map { calendar.component(.hour, from: $0) }, [0, 0, 0, 0])
    }

    // MARK: Finding 3: what mustn't be doubted, and what's saved

    private func emptied(_ ppm: @escaping (Int) -> Double, run: Int = 120) throws -> CO2SessionAir.Estimate {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3), .init(at: at(2), people: 0)])
        return try CO2AirRules.estimate(session: session(), minutes: minutes(run: run, ppm: ppm), air: air, volumeCubicMeters: 75)
    }

    func testAFallReachingOutdoorAirIsNotDoubted() throws {
        let estimate = try emptied { 440.44 + 900 * exp(-Double(max($0 - 5, 0)) / 30) + self.wobble($0) }
        XCTAssertTrue(estimate.fitsTheReadings)
        XCTAssertNil(estimate.levelsOffAtPPM)
    }

    /// A sensor reading 50 to 70 ppm high isn't someone in the room.
    func testASensorReadingHighIsNotDoubted() throws {
        for offset in [50.0, 70.0] {
            let estimate = try emptied { 440.44 + offset + 900 * exp(-Double(max($0 - 5, 0)) / 30) + self.wobble($0) }
            XCTAssertNil(estimate.levelsOffAtPPM, "\(offset)")
        }
    }

    func testTheDoubtSavesWhereItLevelledOffAndTheScreenSaysSo() throws {
        let estimate = try emptied { 800 + 600 * exp(-Double(max($0 - 5, 0)) / 60) }
        XCTAssertEqual(try XCTUnwrap(estimate.levelsOffAtPPM), 800, accuracy: 5)
        XCTAssertNil(estimate.infectionRiskPercent)
        var answered = session()
        answered.stoppedAt = at(120)
        answered.logReadAt = at(120)
        answered.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 3)], estimate: estimate)
        // Task b85: where it levelled off, and what to change on the form.
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered, whyNot: nil), "CO2 leveled off around 800 ppm, well above outdoor air (about 440), so someone was likely still in the room. If someone stayed, set the people row where CO2 started falling to how many stayed (not 0), then tap Work Out the Fresh Air.")
    }

    /// Nobody in the kept minutes: there's no breath to find, so the file doesn't pretend it found one.
    func testExhalationIsZeroWhenNobodyWasInTheMinutes() throws {
        XCTAssertEqual(try emptied { 440.44 + 900 * exp(-Double(max($0 - 5, 0)) / 30) + self.wobble($0) }.exhalationRate, 0)
    }

    func testAFileWithoutTheNewFieldsStillReads() throws {
        let old = #"{"peopleChanges":[{"at":0,"people":2}],"airChangedAt":[10],"estimate":{"volumeCubicMeters":60,"airChangesPerHour":[1],"litersPerSecond":[10],"exhalationRate":0.5,"rootMeanSquarePPM":5,"readingsUsed":50,"fitsTheReadings":true,"exposedPeople":1,"modelVersion":"x"}}"#
        let air = try JSONDecoder().decode(CO2SessionAir.self, from: Data(old.utf8))
        XCTAssertNil(air.airChangedSources)
        XCTAssertNil(air.refusal)
        XCTAssertNil(air.estimate?.levelsOffAtPPM)
        XCTAssertNil(air.peopleChanges[0].timeSource)
        XCTAssertEqual(CO2AirForm(saved: air, prefilledAirChanges: []).air(startedAt: start).airChangedSources, [.unknown])
    }

    // MARK: Finding 1: the log

    private func finished(minutesRun: Int = 60, interval: Int? = 60) -> CO2Session {
        var made = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: interval)
        made.stoppedAt = at(Double(minutesRun))
        return made
    }

    func testAnEmptyDownloadDoesNotMarkTheLogRead() {
        XCTAssertFalse(CO2LogRead.outcome(session: finished(), log: []).marksRead)
    }

    func testADownloadOfOtherHoursDoesNotMarkTheLogRead() {
        let earlier = (0..<10).map { reading($0 - 100, 600) }
        let outcome = CO2LogRead.outcome(session: finished(), log: earlier)
        XCTAssertFalse(outcome.marksRead)
        XCTAssertNil(outcome.agedOffBefore, "the sensor may yet hold it")
    }

    func testAWholeReadingIsReadWithNothingAged() {
        let outcome = CO2LogRead.outcome(session: finished(), log: (-30..<70).map { reading($0, 600) })
        XCTAssertEqual(outcome, .init(marksRead: true, agedOffBefore: nil))
    }

    func testALateReadCoveringPartIsMarkedAndSaysWhatWentFirst() {
        let outcome = CO2LogRead.outcome(session: finished(), log: (20..<70).map { reading($0, 600) })
        XCTAssertTrue(outcome.marksRead)
        XCTAssertEqual(outcome.agedOffBefore, at(20))
        XCTAssertEqual(CO2SessionText.agedOffLine(before: at(20), timeZone: utc), "The sensor had already lost this reading's earliest minutes, up to Fri, Jan 15 at 8:20 AM.")
    }

    func testAReadTooLateForAnyMinuteSaysSoAndIsNotTriedAgain() {
        var gone = finished()
        let outcome = CO2LogRead.outcome(session: gone, log: (100..<200).map { reading($0, 600) })
        XCTAssertFalse(outcome.marksRead)
        XCTAssertEqual(outcome.agedOffBefore, at(100))
        gone.logAgedOffBefore = outcome.agedOffBefore
        XCTAssertTrue(gone.logIsGone)
        XCTAssertNil(CO2CatchUp.waitingForLog([gone], sensorID: sensor))
    }

    /// Stopped inside its first minute: nothing could have been logged, and it mustn't wait for ever.
    func testAReadingTooShortToHaveLoggedAnythingIsRead() {
        var short = finished(minutesRun: 0)
        short.stoppedAt = start.addingTimeInterval(30)
        XCTAssertTrue(CO2LogRead.outcome(session: short, log: []).marksRead)
    }

    func testTheScreenGivesTheDeadlineFromTheSensorsOwnLimit() {
        let reading = finished()
        XCTAssertEqual(CO2LogLimit.lastSafeDate(for: reading), at(5040))
        XCTAssertEqual(CO2SessionText.logWaits(session: reading, now: at(100), timeZone: utc), "Open this room near the sensor by Mon, Jan 18 at 8:00 PM to bring in this reading's minutes.")
        XCTAssertEqual(CO2SessionText.logWaits(session: reading, now: at(5041), timeZone: utc), "Open this room near the sensor soon to bring in this reading's minutes: the earliest may have gone from the sensor already.")
    }

    func testAWaitingReadingKeepsItsReminderUntilTheMinutesStartToGo() {
        let reading = finished()
        XCTAssertEqual(CO2LogLimit.waitingReminderDate(for: reading, now: at(100)), at(4320))
        XCTAssertEqual(CO2LogLimit.waitingReminderDate(for: reading, now: at(4400)), at(4460), "past the usual date: an hour on")
        XCTAssertEqual(CO2LogLimit.waitingReminderDate(for: reading, now: at(5030)), at(5040), "never later than the last safe date")
        XCTAssertNil(CO2LogLimit.waitingReminderDate(for: reading, now: at(5040)))
    }

    func testTheRunningLineSaysSomeMinutesHaveGonePastTheLogsLimit() {
        XCTAssertEqual(CO2SessionText.runningLine(session: session(), now: at(5100), timeZone: utc), "Running for 3 days 13 h. The sensor has already lost some of the earliest minutes: tap Stop soon to keep the rest.")
    }

    // MARK: Finding 2: where a time came from

    func testAPrefilledRowSaysSoUntilItsMoved() {
        var form = CO2AirForm(saved: nil, prefilledAirChanges: [at(10)])
        XCTAssertTrue(form.airRows[0].isFromRoomLog)
        XCTAssertEqual(CO2SessionText.fromRoomLog, "From this room's log")
        XCTAssertEqual(form.air(startedAt: start).airChangedSources, [.roomLog])
        form.airRows[0].at = at(12)
        XCTAssertFalse(form.airRows[0].isFromRoomLog)
        XCTAssertEqual(form.air(startedAt: start).airChangedSources, [.typed])
    }

    func testEachTimesSourceIsSavedAndReadBack() throws {
        var form = CO2AirForm(saved: nil, prefilledAirChanges: [at(10)])
        form.airRows.append(.init(at: at(30)))
        form.peopleRows.append(.init(at: at(40), people: 0))
        var moved = CO2AirForm.PeopleRow(at: at(50), people: 2)
        moved.at = at(51)
        form.peopleRows.append(moved)
        form.answer(.airChanged, about: CO2Fall(startedAt: at(20), endedAt: at(25), fromPPM: 900, toPPM: 700), at: at(100))
        let air = form.air(startedAt: start)
        XCTAssertEqual(air.airChangedSources, [.roomLog, .untouchedDefault, .fallAnswer])
        XCTAssertEqual(air.peopleChanges.map(\.timeSource), [nil, .untouchedDefault, .typed])
        let back = try JSONDecoder().decode(CO2SessionAir.self, from: JSONEncoder().encode(air))
        XCTAssertEqual(CO2AirForm(saved: back, prefilledAirChanges: []).air(startedAt: start).airChangedSources, air.airChangedSources)
        XCTAssertTrue(CO2AirForm(saved: back, prefilledAirChanges: []).airRows[0].isFromRoomLog)
        XCTAssertFalse(CO2AirForm(saved: back, prefilledAirChanges: []).differs(from: back, startedAt: start))
    }

    func testASourceFromALaterBuildDoesNotCostTheFile() throws {
        let air = try JSONDecoder().decode(CO2SessionAir.self, from: Data(#"{"peopleChanges":[],"airChangedAt":[1],"airChangedSources":["somethingNew"]}"#.utf8))
        XCTAssertEqual(air.airChangedSources, [.unknown])
    }

    // MARK: Findings 4, 5, 7: true words about the rows

    private func movingMinutes() -> [CO2SessionMinute] {
        minutes(run: 90) { 500 + min(Double($0), 60) * 12 - max(Double($0) - 60, 0) * 15 + self.wobble($0) }
    }

    func testAShortStretchIsRefusedWithItsOwnWordsWhereverItIs() {
        for time in [at(8), at(87)] {
            let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 20), .init(at: at(60), people: 0)], airChangedAt: [time])
            XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: movingMinutes(), air: air, volumeCubicMeters: 144)) {
                XCTAssertEqual($0 as? CO2AirRules.Refusal, .airChangesTooClose)
            }
        }
    }

    func testTooManyRowsForTheReadingIsNotCalledTooShort() {
        let times = stride(from: 11.0, to: 84, by: 6).map(at)
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 20)], airChangedAt: times)
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: movingMinutes(), air: air, volumeCubicMeters: 144)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .airChangesTooClose)
        }
        XCTAssertFalse(CO2SessionText.refusalLine(.airChangesTooClose).contains("too short"))
    }

    func testTheFallsWindowAnswerIsOnlyOfferedWhereItCanGetANumber() {
        let built = movingMinutes()
        let late = CO2Fall(startedAt: at(87), endedAt: at(89), fromPPM: 1200, toPPM: 900)
        let fine = CO2Fall(startedAt: at(60), endedAt: at(80), fromPPM: 1200, toPPM: 900)
        XCTAssertFalse(CO2AirForm().offersAirChangedAnswer(about: late, minutes: built))
        XCTAssertTrue(CO2AirForm().offersAirChangedAnswer(about: fine, minutes: built))
    }

    func testARefusalOfTheRowsSaysToTryRemovingOne() {
        XCTAssertEqual(CO2SessionText.refusalLine(.airChangesNotPinned), "This reading can't tell the fresh air apart on each side of a window, door, or fan change: try removing one.")
        XCTAssertEqual(CO2SessionText.whyNotLine(.airChangesNotPinned, minutes: []), CO2SessionText.refusalLine(.airChangesNotPinned))
    }

    /// Build 79: the fit itself refuses this way, not only the words. Four people for an hour and a half, then
    /// nobody, 1.5 air changes an hour throughout, made by the fit's own model. The fall pins the air down on
    /// its own; a window row an hour after everyone left leaves a last stretch that has nearly levelled, so
    /// its own air change could be half or double and the curve would barely move.
    func testAWindowRowWhoseStretchCanNotPinItsAirIsRefusedByTheFit() throws {
        let count = 180
        let end = Double(count - 1) / 60
        let times = (0..<count).map { Double($0) / 60 }
        let row = 2.5
        let occupancy = try Caimira.IntPiecewiseConstant(transitionTimes: [0, 1.5, end], values: [4, 0])
        let model = try Caimira.CO2DataModel(volume: 75, occupancy: occupancy, ventilationTransitionTimes: [0, row, end],
                                             times: times, concentrations: times.map { _ in 0 }, startConcentration: 600)
        let curve = model.predicted(exhalationRate: 0.6, airChanges: [1.5, 1.5])
        let built = minutes(run: count) { curve[$0] }
        let people: [CO2SessionAir.PeopleChange] = [.init(at: start, people: 4), .init(at: at(90), people: 0)]
        XCTAssertNil(CO2AirRules.whyNot(minutes: built, volumeCubicMeters: 75), "the reading itself is fine")
        XCTAssertFalse(CO2AirRules.hasShortStretch(minutes: built, airChangedAt: [at(row * 60)]), "not a stretch too short")
        let without = try CO2AirRules.estimate(session: session(), minutes: built, air: CO2SessionAir(peopleChanges: people), volumeCubicMeters: 75)
        XCTAssertTrue(without.fitsTheReadings)
        XCTAssertEqual(without.airChangesPerHour[0], 1.5, accuracy: 0.05)
        let with = CO2SessionAir(peopleChanges: people, airChangedAt: [at(row * 60)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: session(), minutes: built, air: with, volumeCubicMeters: 75)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .airChangesNotPinned)
        }
    }

    func testAnErrorThatIsNotARefusalNeverSaysTooShort() throws {
        let line = try XCTUnwrap(CO2SessionText.savedRefusalLine(CO2AirRules.notWorkedOut))
        XCTAssertFalse(line.contains("too short"))
        XCTAssertEqual(line, CO2SessionText.airNotWorkedOut)
        XCTAssertNil(CO2SessionText.savedRefusalLine(nil))
    }

    /// Low 16: the reason survives reopening.
    func testARefusalsReasonIsSavedAndReadBack() throws {
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 0)], refusal: CO2AirRules.Refusal.noPeople.rawValue)
        let back = try JSONDecoder().decode(CO2SessionAir.self, from: JSONEncoder().encode(air))
        XCTAssertEqual(CO2SessionText.savedRefusalLine(back.refusal), CO2SessionText.airNeedsPeople)
    }

    // MARK: Finding 6, low 19: the estimate goes with a stale answer

    func testTheEstimateGoesWhenTheFormNoLongerMatches() {
        var form = CO2AirForm(saved: CO2SessionAir(peopleChanges: [.init(at: start, people: 2)]), prefilledAirChanges: [])
        let saved = form.air(startedAt: start)
        XCTAssertFalse(form.differs(from: saved, startedAt: start))
        form.airCleanerRunning = true
        XCTAssertTrue(form.differs(from: saved, startedAt: start), "turning on the air cleaner hides it")
    }

    func testANewSizeForTheRoomMakesTheAnswerStale() throws {
        let estimate = try emptied { 440.44 + 900 * exp(-Double(max($0 - 5, 0)) / 30) + self.wobble($0) }
        XCTAssertFalse(CO2AirRules.roomSizeChanged(since: estimate, volumeCubicMeters: 75))
        XCTAssertTrue(CO2AirRules.roomSizeChanged(since: estimate, volumeCubicMeters: 90))
        XCTAssertFalse(CO2AirRules.roomSizeChanged(since: estimate, volumeCubicMeters: nil))
        XCTAssertFalse(CO2AirRules.roomSizeChanged(since: nil, volumeCubicMeters: 90))
    }

    func testTheStaleLineCoversTheAirCleaner() {
        XCTAssertEqual(CO2SessionText.airStale, "You've changed the people, times, or air cleaner since this was worked out, so tap Work Out the Fresh Air to update it.")
    }

    // MARK: Finding 8: an unreadable file

    func testAnUnreadableFileMovesAsideBeforeAnythingOverwritesIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(CO2SessionsFile.fileName)
        try Data("not json".utf8).write(to: file)
        XCTAssertThrowsError(try CO2SessionsFile.load(from: folder))
        let name = try CO2SessionsFile.setAside(in: folder, at: start)
        XCTAssertEqual(name, "co2-sessions-unreadable-20270115T080000Z.json")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8), "not json")
        XCTAssertEqual(try CO2SessionsFile.load(from: folder), [])
        try CO2SessionsFile.save([session()], to: folder)
        try Data("again".utf8).write(to: file)
        XCTAssertEqual(try CO2SessionsFile.setAside(in: folder, at: start), "co2-sessions-unreadable-20270115T080000Z-2.json")
    }

    func testAnUnknownAnswerDoesNotCostTheFile() throws {
        let json = #"{"suggestedAt":0,"fromPPM":900,"toPPM":700,"answer":"somethingNew","answeredAt":10}"#
        let question = try JSONDecoder().decode(CO2SessionAir.FallQuestion.self, from: Data(json.utf8))
        XCTAssertEqual(question.answer, .unknown)
    }

    // MARK: Finding 9: no scan

    func testWithNoScanTheCoachSaysToScanFirstAtAnyTime() {
        for run in [2, 90] {
            XCTAssertEqual(CO2ReadingCoach.look(minutes: minutes(run: run) { 600 + Double($0 % 4) * 3 }, volumeCubicMeters: nil), .needsScan)
        }
        XCTAssertEqual(CO2SessionText.coachLine(.needsScan), "Scan the room first: the fresh air depends on its size.")
    }

    // MARK: Low 12: the log arrives with the page open

    func testPrefilledChangesJoinAFormAlreadyOpen() {
        var form = CO2AirForm(saved: nil, prefilledAirChanges: [])
        form.airRows.append(.init(at: at(31), origin: .typed))
        form.addPrefilled([at(30), at(50)])
        XCTAssertEqual(form.airRows.map(\.at), [at(31), at(50)], "a row already there isn't doubled or moved")
        XCTAssertTrue(form.airRows[1].isFromRoomLog)
    }

    // MARK: The unreachable line

    func testNoLineSaysSomethingWentWrong() {
        let line = CO2SessionText.leftOutLine(CO2SessionQuality(minutesRun: 10, settling: 5, kept: 3, flagged: 2, stuck: 0, moved: 0, breath: 0, gap: 2))
        XCTAssertEqual(line, "2 minutes left out: the sensor has no reading for them.")
    }

    // Finding 8, the controller's ruling: only a damaged file moves aside. A file the iPad couldn't open just now stays.
    func testOnlyADamagedSessionsFileMovesAside() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("not json".utf8).write(to: directory.appendingPathComponent(CO2SessionsFile.fileName))
        XCTAssertThrowsError(try CO2SessionsFile.load(from: directory)) { error in
            XCTAssertEqual(CO2SessionsFile.failure(of: error), .damaged)
        }
        XCTAssertEqual(CO2SessionsFile.failure(of: CocoaError(.fileReadNoPermission)), .notOpenedJustNow)
    }

    func testTheLinesForAnUnopenedFileSayWhatToDoAndNameNoFile() {
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.sessionsSetAside))
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.sessionsNotOpened))
        XCTAssertFalse(CO2SessionText.sessionsSetAside.contains(".json"))
    }

    func testAReadingWithNoReadingsHasNoChart() {
        XCTAssertFalse(CO2ChartRules.hasReadings([]))
        XCTAssertTrue(CO2ChartRules.hasReadings(minutes(run: 3) { _ in 600 }))
    }
}
