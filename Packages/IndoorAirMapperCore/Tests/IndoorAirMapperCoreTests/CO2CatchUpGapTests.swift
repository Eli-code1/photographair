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
}
