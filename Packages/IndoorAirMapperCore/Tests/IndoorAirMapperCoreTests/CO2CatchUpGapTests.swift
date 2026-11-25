import XCTest
@testable import IndoorAirMapperCore

/// The owner, build 81: a big gap in a running reading that isn't backfilled. The page fills it by itself,
/// and a catch-up that came too soon, or came back empty, is tried again instead of dropped.
final class CO2CatchUpGapTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func minutes(_ pattern: [Bool]) -> [CO2SessionMinute] {
        pattern.enumerated().map { index, has in
            let time = start.addingTimeInterval(Double(index) * 60)
            let reading = has ? CO2Reading(time: time, co2PPM: 600, temperatureCelsius: 21, humidityPercent: 45, pressureHPa: 1010, sensorID: "Aranet4 12345", source: .live) : nil
            return CO2SessionMinute(index: index, start: time, reading: reading, flags: index < CO2SessionRules.settleMinutes ? [.settling] : [])
        }
    }

    func testAGapOfMoreThanAFewMinutesPastTheSettleIsOne() {
        let pattern = Array(repeating: true, count: 6) + Array(repeating: false, count: 4) + Array(repeating: true, count: 8)
        XCTAssertTrue(CO2CatchUp.hasGap(minutes: minutes(pattern)))
    }

    /// Audit CO2UI-10: a sensor that logs every 5 minutes leaves 4 of every 5 minutes empty, and the page downloaded
    /// the whole log every 5 minutes to fill gaps it can't fill. The gap scales with the sensor's interval.
    func testTheEmptyMinutesOfASlowerSensorAreNotAGap() {
        let everyFifth = (0..<40).map { $0 < 5 || $0 % 5 == 0 }
        XCTAssertFalse(CO2CatchUp.hasGap(minutes: minutes(everyFifth), sensorIntervalSeconds: 300))
        XCTAssertTrue(CO2CatchUp.hasGap(minutes: minutes(everyFifth), sensorIntervalSeconds: 60))
        let longGap = Array(repeating: true, count: 6) + Array(repeating: false, count: 20) + Array(repeating: true, count: 8)
        XCTAssertTrue(CO2CatchUp.hasGap(minutes: minutes(longGap), sensorIntervalSeconds: 300), "a real gap is still one")
    }

    func testAShortGapIsNotOne() {
        let pattern = Array(repeating: true, count: 6) + Array(repeating: false, count: 3) + Array(repeating: true, count: 8)
        XCTAssertFalse(CO2CatchUp.hasGap(minutes: minutes(pattern)))
    }

    func testTheSettleItselfIsNotAGap() {
        let pattern = Array(repeating: false, count: 5) + Array(repeating: true, count: 10)
        XCTAssertFalse(CO2CatchUp.hasGap(minutes: minutes(pattern)))
    }

    func testTheLatestMinutesAreLeftAloneBecauseTheirReadingIsStillOnItsWay() {
        let pattern = Array(repeating: true, count: 10) + Array(repeating: false, count: CO2CatchUp.recentMinutesLeftAlone)
        XCTAssertFalse(CO2CatchUp.hasGap(minutes: minutes(pattern)))
    }

    func testAReadingWithNothingYetHasAGapOnceItIsLongEnough() {
        XCTAssertFalse(CO2CatchUp.hasGap(minutes: minutes(Array(repeating: false, count: 8))))
        XCTAssertTrue(CO2CatchUp.hasGap(minutes: minutes(Array(repeating: false, count: 12))))
    }

    func testATryThatCameBackEmptyIsTriedAgainSoonerThanAGoodOne() {
        XCTAssertEqual(CO2CatchUp.step(sensorHeard: true, isBusy: false, cameraRuns: false, lastTry: start, lastTryGotNothing: true, now: start.addingTimeInterval(CO2CatchUp.secondsBeforeAnotherTryAfterNothing - 1)), .skip)
        XCTAssertEqual(CO2CatchUp.step(sensorHeard: true, isBusy: false, cameraRuns: false, lastTry: start, lastTryGotNothing: true, now: start.addingTimeInterval(CO2CatchUp.secondsBeforeAnotherTryAfterNothing)), .read)
        XCTAssertEqual(CO2CatchUp.step(sensorHeard: true, isBusy: false, cameraRuns: false, lastTry: start, lastTryGotNothing: false, now: start.addingTimeInterval(CO2CatchUp.secondsBeforeAnotherTryAfterNothing)), .skip)
    }

    func testTheGapIsOnlyLookedForOnceAnotherTryWouldBeAllowed() {
        XCTAssertTrue(CO2CatchUp.mayLookForGap(lastTry: nil, lastTryGotNothing: false, now: start))
        XCTAssertFalse(CO2CatchUp.mayLookForGap(lastTry: start, lastTryGotNothing: false, now: start.addingTimeInterval(299)))
        XCTAssertTrue(CO2CatchUp.mayLookForGap(lastTry: start, lastTryGotNothing: false, now: start.addingTimeInterval(300)))
    }

    func testTheReasonAnEmptyCatchUpReadNothing() {
        XCTAssertNil(CO2CatchUp.whyNothing(logCount: 120, insideCount: 5, newest: start, startedAt: start))
        XCTAssertEqual(CO2CatchUp.whyNothing(logCount: 0, insideCount: 0, newest: nil, startedAt: start), "the sensor gave an empty log")
        let why = CO2CatchUp.whyNothing(logCount: 120, insideCount: 0, newest: start.addingTimeInterval(-60), startedAt: start)
        XCTAssertEqual(why, "the log's newest reading is 60 s before the reading began")
    }

    /// Audit CO2UI-10, its second case: a finished reading whose minutes the log doesn't hold downloaded the whole log
    /// every 5 minutes while the sensor was heard. Each read that leaves it waiting doubles the wait, to 6 hours at most.
    func testReadsThatLeaveAReadingWaitingBackOff() {
        XCTAssertEqual(CO2CatchUp.waitForWaitingLog(readsThatLeftItWaiting: 0), 300)
        XCTAssertEqual(CO2CatchUp.waitForWaitingLog(readsThatLeftItWaiting: 1), 600)
        XCTAssertEqual(CO2CatchUp.waitForWaitingLog(readsThatLeftItWaiting: 3), 2_400)
        XCTAssertEqual(CO2CatchUp.waitForWaitingLog(readsThatLeftItWaiting: 20), 6 * 3600)
    }

    // MARK: Review 2, M4: what counts, and newer readings never wait behind an older one

    private func waiting(stoppedAt minute: Double) -> CO2Session {
        var made = CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: start.addingTimeInterval((minute - 60) * 60),
                              placement: .notPlaced(heightMeters: nil), notes: "", sensorIntervalSeconds: 60)
        made.stoppedAt = start.addingTimeInterval(minute * 60)
        return made
    }

    /// A sensor at the edge of range: a read that times out, loses the connection or finds another read under way
    /// brings no log down, so it never grows the wait. Before, each one doubled it, up to 6 hours.
    func testOnlyAReadThatBroughtALogDownBacksOff() {
        let now = start.addingTimeInterval(3600)
        let earlier = CO2CatchUp.WaitingLogBackOff(reads: 2, lastRead: start)
        XCTAssertNil(CO2CatchUp.backOff(afterRead: false, stillWaiting: true, previous: nil, now: now))
        XCTAssertEqual(CO2CatchUp.backOff(afterRead: false, stillWaiting: true, previous: earlier, now: now), earlier, "a failed read changes nothing")
        XCTAssertEqual(CO2CatchUp.backOff(afterRead: true, stillWaiting: true, previous: nil, now: now), .init(reads: 1, lastRead: now))
        XCTAssertEqual(CO2CatchUp.backOff(afterRead: true, stillWaiting: true, previous: earlier, now: now), .init(reads: 3, lastRead: now))
        XCTAssertNil(CO2CatchUp.backOff(afterRead: true, stillWaiting: false, previous: earlier, now: now), "its minutes came in")
    }

    /// Two readings wait on one sensor. The older one's minutes aren't in the log, so it backs off; the newer one,
    /// stopped away from the sensor, is read as soon as the sensor is heard.
    func testANewerReadingNeverWaitsBehindAnOlderOneThatBacksOff() {
        let older = waiting(stoppedAt: 0)
        let newer = waiting(stoppedAt: 300)
        let sessions = [older, newer]
        let now = start.addingTimeInterval(400 * 60)
        let backingOff = [older.id: CO2CatchUp.WaitingLogBackOff(reads: 6, lastRead: now.addingTimeInterval(-600))]
        XCTAssertEqual(CO2CatchUp.waitingLogToRead(sessions, sensorID: "Aranet4 12345", backOffs: backingOff, now: now)?.id, newer.id)
        XCTAssertEqual(CO2CatchUp.waitingLogToRead(sessions, sensorID: "Aranet4 12345", backOffs: [:], now: now)?.id, older.id, "oldest first, as before")
        // Both backing off: the sensor waits until one of them may be read again.
        let both = backingOff.merging([newer.id: CO2CatchUp.WaitingLogBackOff(reads: 1, lastRead: now.addingTimeInterval(-60))]) { $1 }
        XCTAssertNil(CO2CatchUp.waitingLogToRead(sessions, sensorID: "Aranet4 12345", backOffs: both, now: now))
        XCTAssertEqual(CO2CatchUp.waitingLogToRead(sessions, sensorID: "Aranet4 12345", backOffs: both, now: now.addingTimeInterval(600))?.id, newer.id)
        XCTAssertNil(CO2CatchUp.waitingLogToRead(sessions, sensorID: "Aranet4 2A7F1", backOffs: [:], now: now))
    }
}
