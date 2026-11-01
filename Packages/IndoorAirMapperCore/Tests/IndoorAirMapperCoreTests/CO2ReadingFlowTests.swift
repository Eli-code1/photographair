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

    func testTheRunningHintUsesTheFitsOwnLength() {
        XCTAssertEqual(CO2SessionText.runningAirHint, "After 30 minutes or more with people coming or going, the app can work out the room's fresh air.")
        XCTAssertTrue(CO2SessionText.runningAirHint.contains("\(Int(CO2AirRules.minimumHours * 60)) minutes"))
    }

    func testALongEnoughReadingWithNoAnswerOffersFreshAir() {
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: 90)), "Fresh air: tap to work it out")
    }

    func testAShortReadingOffersNothing() {
        XCTAssertNil(CO2SessionText.pastRowAirLine(finished(minutes: 20)))
    }

    /// The row and the fit agree at the edge: the first kept minute comes after the settle, and the
    /// fit asks for `minimumHours` between the first kept minute and the last.
    func testTheRowsEdgeIsTheFitsEdge() throws {
        func refusal(_ count: Int) -> CO2AirRules.Refusal? {
            let readings = (0..<count).map { index -> CO2Reading in
                var made = reading(atSecond: Double(index * 60))
                made.co2PPM = 600 + index * 10
                return made
            }
            let minutes = CO2SessionRules.minutes(start: start, stop: start.addingTimeInterval(Double(count * 60)), sensorID: sensor, readings: readings)
            let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
            do {
                _ = try CO2AirRules.estimate(session: session(), minutes: minutes, air: air, volumeCubicMeters: 75)
                return nil
            } catch {
                return error as? CO2AirRules.Refusal
            }
        }
        XCTAssertEqual(refusal(35), .tooFewReadings)
        XCTAssertNotEqual(refusal(36), .tooFewReadings)
        XCTAssertNil(CO2SessionText.pastRowAirLine(finished(minutes: 35)))
        XCTAssertEqual(CO2SessionText.pastRowAirLine(finished(minutes: 36)), CO2SessionText.freshAirTapToWorkOut)
    }

    func testAReadingWithTooFewKeptMinutesOffersNothing() {
        XCTAssertNil(CO2SessionText.pastRowAirLine(finished(minutes: 90, kept: CO2AirRules.readingsPerFittedValue - 1)))
    }

    func testARunningReadingOrOneWaitingForItsLogOffersNothing() {
        XCTAssertNil(CO2SessionText.pastRowAirLine(session()))
        var waiting = finished(minutes: 90)
        waiting.logReadAt = nil
        XCTAssertNil(CO2SessionText.pastRowAirLine(waiting))
    }

    func testAnAnswerIsTheAirLineWithEachStretchOnItsOwnLine() {
        var answered = finished(minutes: 90)
        answered.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], estimate: estimate(airChanges: [2.1], litersPerSecond: [50]))
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered), "2.1 air changes an hour (about 50 L/s)")
        answered.air?.estimate = estimate(airChanges: [2.1, 4], litersPerSecond: [50, 96])
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered), "2.1 air changes an hour (about 50 L/s)\n4.0 air changes an hour (about 96 L/s)")
    }

    func testAnAnswerThatDoesNotFitSaysSo() {
        var answered = finished(minutes: 90)
        answered.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)], estimate: estimate(airChanges: [2.1], litersPerSecond: [50], fits: false))
        XCTAssertEqual(CO2SessionText.pastRowAirLine(answered), CO2SessionText.airLooksOff)
    }

    /// Who was there was saved, but the fit refused: there's still no answer.
    func testARefusedFitStillOffersFreshAir() {
        var refused = finished(minutes: 90)
        refused.air = CO2SessionAir(peopleChanges: [.init(at: start, people: 2)])
        XCTAssertEqual(CO2SessionText.pastRowAirLine(refused), CO2SessionText.freshAirTapToWorkOut)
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
        XCTAssertEqual(CO2SessionText.logReminder(afterSeconds: 3 * 24 * 3600), "Your CO2 reading has run for 3 days: open the app and tap Stop so nothing's lost.")
    }

    func testTheReminderFollowsTheSensorsInterval() {
        XCTAssertEqual(CO2LogLimit.reminderDelaySeconds(intervalSeconds: 300), 15 * 24 * 3600)
        XCTAssertEqual(CO2LogLimit.reminderDate(for: session(interval: 120)), start.addingTimeInterval(6 * 24 * 3600))
        XCTAssertEqual(CO2SessionText.logReminder(afterSeconds: 15 * 24 * 3600), "Your CO2 reading has run for 15 days: open the app and tap Stop so nothing's lost.")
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
        for line in [CO2SessionText.runningAirHint, CO2SessionText.freshAirTapToWorkOut, CO2SessionText.couldNotPlace, CO2SessionText.logReminder(afterSeconds: 3 * 24 * 3600)] {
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
}
