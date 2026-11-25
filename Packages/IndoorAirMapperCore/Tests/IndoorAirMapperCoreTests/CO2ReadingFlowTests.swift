import XCTest
@testable import IndoorAirMapperCore

/// Build 75: the fresh air lines, the catch-up during a running reading, the reminder before the
/// sensor's log runs out, and the way out from placing the sensor.
final class CO2ReadingFlowTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let sensor = "Aranet4 12345"

    private func session(interval: Int? = 60) -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: interval)
    }

    private func reading(atSecond second: TimeInterval, live: Bool = false) -> CO2Reading {
        CO2Reading(time: start.addingTimeInterval(second), co2PPM: 700, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: live ? .live : .history)
    }

    /// A finished reading with its log read and every minute after the settle kept.
    private func finished(minutes: Int, kept: Int? = nil) -> CO2Session {
        var result = session()
        let checked = max(0, minutes - CO2SessionRules.settleMinutes)
        result.stoppedAt = start.addingTimeInterval(Double(minutes * 60))
        result.logReadAt = result.stoppedAt
        result.quality = CO2SessionQuality(minutesRun: minutes, settling: minutes - checked, kept: kept ?? checked, flagged: checked - (kept ?? checked), stuck: 0, moved: 0, breath: 0, gap: 0)
        return result
    }

    private func estimate(airChanges: [Double], litersPerSecond: [Double], fits: Bool = true) -> CO2SessionAir.Estimate {
        CO2SessionAir.Estimate(volumeCubicMeters: 75, airChangesPerHour: airChanges, litersPerSecond: litersPerSecond, exhalationRate: 0.5, rootMeanSquarePPM: 10, readingsUsed: 100, fitsTheReadings: fits, infectionRiskPercent: nil, exposedPeople: 1, modelVersion: "test")
    }

    // MARK: The fresh air lines

    /// Fix round 1 of b87 (S3): the running hint promised the old rule (40 minutes with people coming and going); it
    /// showed nowhere and is gone, with the coach's own lines that nothing showed.
    func testNoRunningTextPromisesTheOldRule() {
        for text in CO2SessionText.allTexts + CO2StopWarning.allTexts {
            XCTAssertFalse(text.contains("coming or going"), text)
            XCTAssertFalse(text.contains("coming in or leaving, to get one"), text)
        }
    }

    func testALongEnoughReadingWithNoAnswerOffersFreshAir() {
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: 90), whyNot: nil), "Air exchange: tap to work it out")
    }

    /// The row and the fit agree at the edge: the first kept minute comes after the settle, and the
    /// fit asks for `minimumHours` between the first kept minute and the last.
    func testTheRowsEdgeIsTheFitsEdge() throws {
        func minutes(_ count: Int) -> [CO2SessionMinute] {
            let readings = (0..<count).map { index -> CO2Reading in
                var made = reading(atSecond: Double(index * 60))
                made.co2PPM = 600 + index * 10
                return made
            }
            return CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(Double(count * 60)), sensorID: sensor, readings: readings)
        }
        func refusal(_ count: Int) -> CO2AirRules.Refusal? {
            let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
            do {
                _ = try CO2AirRules.estimate(session: session(), minutes: minutes(count), air: air, volumeCubicMeters: 75)
                return nil
            } catch {
                return error as? CO2AirRules.Refusal
            }
        }
        XCTAssertEqual(refusal(35), .tooFewReadings)
        XCTAssertNotEqual(refusal(36), .tooFewReadings)
        func row(_ count: Int) -> String? {
            CO2SessionText.pastRowAirLine(finished(minutes: count), whyNot: CO2AirRules.whyNot(minutes: minutes(count), volumeCubicMeters: 75), minutes: minutes(count))
        }
        // Task b85: one minute short, the row says why, as the page does.
        XCTAssertEqual(row(35), CO2SessionText.whyNotLine(.tooFewReadings, minutes: minutes(35)))
        XCTAssertEqual(row(36), CO2SessionText.freshAirTapToWorkOut)
    }

    func testARunningReadingOrOneWaitingForItsLogOffersNothing() {
        XCTAssertNil(CO2SessionText.pastRowAirLine(session(), whyNot: nil))
        var waiting = finished(minutes: 90)
        waiting.logReadAt = nil
        XCTAssertNil(CO2SessionText.pastRowAirLine(waiting, whyNot: nil))
    }

    func testAnAnswerThatDoesNotFitSaysSo() {
        var answered = finished(minutes: 90)
        answered.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], estimate: estimate(airChanges: [2.1], litersPerSecond: [50], fits: false))
        // Task b85j, fix round 2: a CAiMIRA answer from before the new method asks to be worked out again.
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered, whyNot: nil), AirExchangeText.legacyRowLine)
    }

    /// Who was there was saved, but the fit refused: there's still no answer.
    func testARefusedFitStillOffersFreshAir() {
        var refused = finished(minutes: 90)
        refused.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        XCTAssertEqual(CO2SessionText.pastRowAirLine(refused, whyNot: nil), CO2SessionText.freshAirTapToWorkOut)
    }

    // MARK: Catching up while the reading runs

    func testAReadingThatRunsTakesTheLogFromItsStartOn() {
        let log = [reading(atSecond: -60), reading(atSecond: 0), reading(atSecond: 60)]
        let current = session()
        let kept = current.readingsSoFar(fromLog: log)
        XCTAssertEqual(kept.map(\.time), [start, start.addingTimeInterval(60)])
        XCTAssertEqual(kept.map(\.session.id), [current.id, current.id])
    }

    func testAStoppedReadingTakesNothingAfterItsStop() {
        var stopped = session()
        stopped.stoppedAt = start.addingTimeInterval(60)
        XCTAssertEqual(stopped.readingsSoFar(fromLog: [reading(atSecond: 0), reading(atSecond: 60)]).map(\.time), [start])
    }

    /// Each download times the log from the iPad's clock, so a reading comes back a few seconds off.
    func testTheSameReadingFromASecondDownloadIsLeftOut() {
        let held = [reading(atSecond: 0), reading(atSecond: 60)]
        let second = [reading(atSecond: 3), reading(atSecond: 63), reading(atSecond: 123)]
        XCTAssertEqual(CO2ReadingsJoin.notYetHeld(second, existing: held).map(\.time), [start.addingTimeInterval(123)])
    }

    /// Audit H5: a held reading of the log without CO2 (a download of build 96 that came back short) doesn't keep
    /// out the same minute with its CO2 from a later download.
    func testAHeldReadingWithoutCO2DoesNotKeepOutOneWithIt() {
        var empty = reading(atSecond: 0)
        empty.co2PPM = nil
        XCTAssertEqual(CO2ReadingsJoin.notYetHeld([reading(atSecond: 3)], existing: [empty]).count, 1)
        var alsoEmpty = reading(atSecond: 3)
        alsoEmpty.co2PPM = nil
        XCTAssertEqual(CO2ReadingsJoin.notYetHeld([alsoEmpty], existing: [empty]).count, 0, "a second empty one is not written again")
    }

    func testTheLogsReadingWithCO2WinsOverTheSameOneWithout() {
        var empty = reading(atSecond: 0)
        empty.co2PPM = nil
        let full = reading(atSecond: 3)
        let joined = CO2ReadingsJoin.joined([empty, full, reading(atSecond: 60)])
        XCTAssertEqual(joined.map(\.time), [start.addingTimeInterval(3), start.addingTimeInterval(60)])
        XCTAssertEqual(joined.map(\.co2PPM), [700, 700])
    }

    /// Review of task 92, L6: a log row without CO2 hid a live row of the same minute that has it.
    func testALogReadingWithoutCO2DoesNotHideALiveOneWithIt() {
        var empty = reading(atSecond: 0)
        empty.co2PPM = nil
        let live = reading(atSecond: 5, live: true)
        XCTAssertEqual(CO2ReadingsJoin.joined([empty, live]).compactMap(\.co2PPM), [700])
        let minutes = CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(60), sensorID: sensor, readings: [empty, live])
        XCTAssertEqual(minutes.first?.reading?.co2PPM, 700)
    }

    /// Review of task 92, L7: a build 96 file can hold thousands of log rows without CO2 beside the same rows with it.
    func testAFileOfThousandsOfEmptyRowsJoinsToTheRowsWithCO2() {
        var rows: [CO2Reading] = []
        for minute in 0..<3000 {
            var empty = reading(atSecond: Double(minute * 60))
            empty.co2PPM = nil
            rows.append(empty)
            rows.append(reading(atSecond: Double(minute * 60 + 2)))
        }
        let joined = CO2ReadingsJoin.joined(rows)
        XCTAssertEqual(joined.count, 3000)
        XCTAssertTrue(joined.allSatisfy { $0.co2PPM == 700 })
    }

    func testAReadingWithoutCO2StaysWhenNothingBetterIsHeld() {
        var empty = reading(atSecond: 0)
        empty.co2PPM = nil
        XCTAssertEqual(CO2ReadingsJoin.joined([empty]).count, 1)
    }

    func testTheMinuteTakesTheReadingWithCO2() {
        var empty = reading(atSecond: 0)
        empty.co2PPM = nil
        let minutes = CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(60), sensorID: sensor, readings: [empty, reading(atSecond: 3)])
        XCTAssertEqual(minutes.first?.reading?.co2PPM, 700)
    }

    func testAReadingSeenInPassingDoesNotKeepOutTheLogsReading() {
        let held = [reading(atSecond: 2, live: true)]
        XCTAssertEqual(CO2ReadingsJoin.notYetHeld([reading(atSecond: 0)], existing: held).count, 1)
    }

    func testAnotherSensorsReadingKeepsNothingOut() {
        var other = reading(atSecond: 0)
        other.sensorID = "Aranet4 2A7F1"
        XCTAssertEqual(CO2ReadingsJoin.notYetHeld([reading(atSecond: 0)], existing: [other]).count, 1)
    }

    func testTheFirstCatchUpReadsAndTheNextWaitsAFewMinutes() {
        func step(lastTry: Date?, now: Date) -> CO2CatchUp.Step {
            CO2CatchUp.step(sensorHeard: true, isBusy: false, cameraRuns: false, lastTry: lastTry, now: now)
        }
        XCTAssertEqual(step(lastTry: nil, now: start), .read)
        XCTAssertEqual(step(lastTry: start, now: start.addingTimeInterval(CO2CatchUp.minimumSecondsBetweenTries - 1)), .skip)
        XCTAssertEqual(step(lastTry: start, now: start.addingTimeInterval(CO2CatchUp.minimumSecondsBetweenTries)), .read)
    }

    func testACatchUpWaitsForTheSensorTheConnectionAndTheCamera() {
        XCTAssertEqual(CO2CatchUp.step(sensorHeard: false, isBusy: false, cameraRuns: false, lastTry: nil, now: start), .wait)
        XCTAssertEqual(CO2CatchUp.step(sensorHeard: true, isBusy: true, cameraRuns: false, lastTry: nil, now: start), .wait)
        XCTAssertEqual(CO2CatchUp.step(sensorHeard: true, isBusy: false, cameraRuns: true, lastTry: nil, now: start), .wait)
    }

    // MARK: The reminder

    func testTheReminderComesAt3DaysAtOneReadingAMinute() {
        XCTAssertEqual(CO2LogLimit.reminderDelaySeconds(intervalSeconds: 60), 3 * 24 * 3600)
        XCTAssertEqual(CO2LogLimit.reminderDate(for: session()), start.addingTimeInterval(3 * 24 * 3600))
        XCTAssertEqual(CO2SessionText.logReminder(afterSeconds: 3 * 24 * 3600, stopsAt: CO2LogLimit.lastSafeDate(for: session()), timeZone: TimeZone(identifier: "UTC")!),
                       "Your CO2 reading has run for 3 days and stops by itself on Mon, Jan 18 at 8:00 PM. Tap Stop near the sensor before then so nothing's lost.")
    }

    func testTheReminderFollowsTheSensorsInterval() {
        XCTAssertEqual(CO2LogLimit.reminderDelaySeconds(intervalSeconds: 300), 15 * 24 * 3600)
        XCTAssertEqual(CO2LogLimit.reminderDate(for: session(interval: 120)), start.addingTimeInterval(6 * 24 * 3600))
        XCTAssertEqual(CO2LogLimit.lastSafeDate(for: session(interval: 300)), start.addingTimeInterval(17.5 * 24 * 3600))
        XCTAssertEqual(CO2SessionText.logReminder(afterSeconds: 15 * 24 * 3600, stopsAt: CO2LogLimit.lastSafeDate(for: session(interval: 300)), timeZone: TimeZone(identifier: "UTC")!),
                       "Your CO2 reading has run for 15 days and stops by itself on Mon, Feb 1 at 8:00 PM. Tap Stop near the sensor before then so nothing's lost.")
    }

    func testAnUnknownIntervalRemindsEarly() {
        XCTAssertEqual(CO2LogLimit.reminderDelaySeconds(intervalSeconds: nil), 3 * 24 * 3600)
        XCTAssertEqual(CO2LogLimit.reminderDelaySeconds(intervalSeconds: 0), 3 * 24 * 3600)
    }

    func testTheReminderComesBeforeTheLogRunsOut() {
        for interval in [60, 120, 300, 600] {
            let lasts = TimeInterval(CO2LogLimit.capacityReadings * interval)
            XCTAssertLessThan(CO2LogLimit.reminderDelaySeconds(intervalSeconds: interval), lasts)
        }
    }

    func testEachReadingHasItsOwnReminder() {
        XCTAssertNotEqual(CO2LogLimit.reminderIdentifier(for: session()), CO2LogLimit.reminderIdentifier(for: session()))
        XCTAssertFalse(CO2LogLimit.reminderIdentifier(for: session()).isEmpty)
    }

    // MARK: The way out from placing

    func testPlacingGoesOnWhileItCanStillHappen() {
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: true, isRoomActive: false, finding: nil, hasGivenUp: false))
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: .lookingAround, hasGivenUp: false))
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: .found, hasGivenUp: false))
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: nil, hasGivenUp: false))
    }

    func testThreeFailedChecksEndPlacing() {
        XCTAssertTrue(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: .found, hasGivenUp: true))
        XCTAssertTrue(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: nil, hasGivenUp: true))
    }

    /// Build 78: the person may still be walking toward the part of the room that was scanned, so
    /// the screen stays and offers the way back (`findingButtons`). The tests are in PlacementPathTests.
    func testARoomNotFoundLeavesTheChoiceToThePerson() {
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: .notFoundYet, hasGivenUp: false))
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: .notFound, hasGivenUp: false))
    }

    func testASessionThatDoesNotHoldTheRoomEndsPlacing() {
        XCTAssertTrue(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: false, finding: nil, hasGivenUp: false))
    }

    /// The give up of an earlier visit says nothing while this one still looks for the room.
    func testAnEarlierGiveUpDoesNotEndASearchThatStillRuns() {
        XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: .lookingAround, hasGivenUp: true))
    }

    // MARK: Placing again

    /// A try that fails leaves an earlier place as it was.
    func testAFailedPlacingKeepsAnEarlierPlace() {
        let earlier = CodableVector3(x: 1, y: 0.8, z: -2)
        XCTAssertEqual(CO2PlaceChoice.placed(earlier).afterPlacingFailed, .placed(earlier))
        XCTAssertEqual(CO2PlaceChoice.placed(earlier).afterPlacingFailed.position, earlier)
    }

    /// With no earlier place, a failed try still lets the reading start, as not placed.
    func testAFailedPlacingWithNoEarlierPlaceIsNotPlaced() {
        XCTAssertEqual(CO2PlaceChoice.undecided.afterPlacingFailed, .notPlaced)
        XCTAssertEqual(CO2PlaceChoice.notPlaced.afterPlacingFailed, .notPlaced)
        XCTAssertNil(CO2PlaceChoice.notPlaced.position)
    }

    /// The line tells the truth about what the failed try left.
    func testTheLineSaysWhatTheFailedTryLeft() {
        let earlier = CO2PlaceChoice.placed(CodableVector3(x: 1, y: 0.8, z: -2))
        XCTAssertEqual(earlier.couldNotPlaceLine, "The iPad couldn't confirm its place in the room, so the sensor keeps the place you marked before. You can still start the reading.")
        XCTAssertEqual(CO2PlaceChoice.notPlaced.couldNotPlaceLine, CO2SessionText.couldNotPlace)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.couldNotPlaceAgain))
    }

    // MARK: The words

    func testTheNewLinesAreInTheWordChecksWithAKind() {
        for line in [CO2SessionText.freshAirTapToWorkOut, CO2SessionText.couldNotPlace, CO2SessionText.logReminder(afterSeconds: 3 * 24 * 3600, stopsAt: Date(timeIntervalSince1970: 302_400))] {
            XCTAssertTrue(CO2SessionText.allTexts.contains(line), line)
        }
        XCTAssertEqual(CO2SessionText.couldNotPlace, "The iPad couldn't confirm its place in the room, so the sensor stays not placed. You can still start the reading.")
        XCTAssertEqual(AppMessage.roomCO2CouldNotPlace.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.roomCO2LogReminder.kind, .mustAct)
    }

    func testTheStartSheetMarksWhatsRequired() {
        XCTAssertEqual(CO2SessionText.sensorHeader, "Sensor (required)")
        XCTAssertEqual(CO2SessionText.placeHeader, "Where it sits (required)")
        XCTAssertEqual(CO2SessionText.heightHeader, "Height (optional)")
        XCTAssertEqual(CO2SessionText.notesHeader, "Notes (optional)")
    }

    func testTheLastSensorIsChosenWhenItIsHeardLate() {
        XCTAssertNil(CO2StartNeeds.sensorToChoose(current: nil, last: "a", inRange: []))
        XCTAssertEqual(CO2StartNeeds.sensorToChoose(current: nil, last: "a", inRange: ["a"]), "a")
        XCTAssertEqual(CO2StartNeeds.sensorToChoose(current: "b", last: "a", inRange: ["a", "b"]), "b", "the person's choice stays")
        XCTAssertNil(CO2StartNeeds.sensorToChoose(current: nil, last: nil, inRange: ["a"]), "someone else's sensor isn't chosen for them")
    }

    /// Audit CO2UI-13: a sensor that can never be set up (old firmware) was told "Try Again" forever.
    func testASecondFailedSetupSaysTheSensorMayNeedAnUpdate() {
        XCTAssertEqual(CO2SessionText.setupNotDoneLine(failedTries: 1), CO2SessionText.setupNotDone)
        XCTAssertEqual(CO2SessionText.setupNotDoneLine(failedTries: 2), CO2SessionText.setupMayNeedUpdate)
        XCTAssertEqual(CO2SessionText.setupNotDoneLine(failedTries: 5), CO2SessionText.setupMayNeedUpdate)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.setupMayNeedUpdate))
    }

    /// Review of task 93, F4: a sensor still logging every 5 minutes gives no air exchange, so the line says so.
    func testTheSecondFailureSaysWhenTheReadingGivesNoAirExchange() {
        XCTAssertEqual(CO2SessionText.setupNotDoneLine(failedTries: 2, reportedIntervalSeconds: 300), CO2SessionText.setupMayNeedUpdateNoAir)
        XCTAssertEqual(CO2SessionText.setupNotDoneLine(failedTries: 2, reportedIntervalSeconds: 60), CO2SessionText.setupMayNeedUpdate)
        XCTAssertEqual(CO2SessionText.setupNotDoneLine(failedTries: 1, reportedIntervalSeconds: 300), CO2SessionText.setupNotDone)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.setupMayNeedUpdateNoAir))
    }

    /// Audit CO2UI-16: the CO2 texts said "2:10 PM" on an iPad set to 24 hour time, beside titles that said "14:10".
    func testClockTimesFollowTheIPadsHourCycle() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let time = Date(timeIntervalSince1970: 1_800_000_000) // 08:00 UTC
        let afternoon = time.addingTimeInterval(6 * 3600 + 600)
        XCTAssertEqual(CO2SessionText.clockFormatter("h:mm a", utc, locale: Locale(identifier: "en_US")).string(from: afternoon), "2:10 PM")
        XCTAssertEqual(CO2SessionText.clockFormatter("h:mm a", utc, locale: Locale(identifier: "en_GB")).string(from: afternoon), "14:10")
        XCTAssertEqual(CO2SessionText.clockFormatter("EEE h:mm a", utc, locale: Locale(identifier: "de_DE")).string(from: afternoon), "Fri 14:10")
        XCTAssertEqual(CO2SessionText.clockFormatter("h:mm", utc, locale: Locale(identifier: "en_GB")).string(from: afternoon), "14:10")
    }
}
