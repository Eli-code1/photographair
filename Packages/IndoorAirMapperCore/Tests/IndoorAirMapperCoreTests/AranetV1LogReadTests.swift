import XCTest
@testable import IndoorAirMapperCore

/// Task 140 (store recheck, pass 05): on an Aranet4 with older firmware the log comes as notifications (the V1 way).
/// The command that asks for the log was written right after notifications were asked for, before the sensor said
/// they were on, so the first chunks could be missed, the download was refused as short and asked for again and
/// again. These are fake callback sequences of one parameter's read through the rule that orders it.
final class AranetV1LogReadTests: XCTestCase {
    private let total = 10

    private func history() -> AranetHistory {
        AranetHistory(totalReadings: total, intervalSeconds: 60, ageSeconds: 5)
    }

    private func chunk(_ parameter: AranetHistoryParameter = .co2, from start: Int, count: Int, value: UInt16 = 612) -> AranetHistoryChunk {
        AranetHistoryChunk(parameter: parameter, intervalSeconds: nil, totalReadings: nil, ageSeconds: nil, start: start, values: Array(repeating: value, count: count))
    }

    /// Takes the chunks the read accepts and says what comes next, as the scanner does after each notification.
    private func take(_ chunks: [AranetHistoryChunk], _ read: inout AranetV1LogRead, _ history: inout AranetHistory) -> AranetV1LogRead.Step {
        for chunk in chunks where read.accepts(chunk) { history.add(chunk) }
        return read.took(history)
    }

    // MARK: The order

    func testTheLogIsAskedForOnlyOnceTheSensorSaysNotificationsAreOn() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertEqual(read.phase, .subscribing, "notifications asked for, nothing written yet")
        XCTAssertEqual(read.askings, 0)
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: history()), .askForLog(start: 1, end: total))
        XCTAssertEqual(read.phase, .collecting)
        XCTAssertEqual(read.askings, 1)
    }

    /// The "off" of the previous parameter can still be on its way when this one asks for "on": it is let go, and
    /// the log is asked for when "on" comes, late or not.
    func testALateConfirmationIsWaitedFor() {
        var read = AranetV1LogRead(parameter: .temperature, totalReadings: total)
        XCTAssertEqual(read.notificationState(isNotifying: false, refused: false, history: history()), .wait)
        XCTAssertEqual(read.phase, .subscribing)
        XCTAssertEqual(read.askings, 0, "nothing written while notifications are off")
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: history()), .askForLog(start: 1, end: total))
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: history()), .wait, "a second confirmation asks no second time")
        XCTAssertEqual(read.askings, 1)
    }

    func testNotificationsNeverConfirmedEndTheParameterWithoutAsking() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertEqual(read.subscriptionTimedOut(isNotifyingNow: false, history: history()), .end(.notificationsNeverOn))
        XCTAssertEqual(read.askings, 0)
        XCTAssertFalse(read.accepts(chunk(from: 1, count: 3)))
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: history()), .wait, "a confirmation after the end is let go")
    }

    /// The system can turn notifications on without telling: when the characteristic says it is notifying by the
    /// time the wait ends, the log is asked for.
    func testATimedOutWaitWithNotificationsOnStillAsks() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertEqual(read.subscriptionTimedOut(isNotifyingNow: true, history: history()), .askForLog(start: 1, end: total))
    }

    func testRefusedNotificationsEndTheParameterWithoutAsking() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertEqual(read.notificationState(isNotifying: false, refused: true, history: history()), .end(.notificationsRefused))
        XCTAssertEqual(read.askings, 0)
    }

    func testChunksArePickedOnlyAfterTheAskAndOnlyOfTheParameter() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertFalse(read.accepts(chunk(from: 1, count: 3)), "nothing was asked for yet")
        _ = read.notificationState(isNotifying: true, refused: false, history: history())
        XCTAssertTrue(read.accepts(chunk(from: 1, count: 3)))
        XCTAssertFalse(read.accepts(chunk(.temperature, from: 1, count: 3)), "a late chunk of another parameter")
    }

    // MARK: A whole read, and what is missed

    func testAWholeReadEndsComplete() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: history), .askForLog(start: 1, end: total))
        XCTAssertEqual(take([chunk(from: 1, count: 4)], &read, &history), .wait)
        XCTAssertEqual(take([chunk(from: 5, count: 6)], &read, &history), .end(.complete))
        XCTAssertTrue(history.isComplete(.co2))
        XCTAssertEqual(read.askings, 1)
    }

    /// The first chunks were missed: when the notifications stop, the log is asked for once more from the first
    /// missing reading, over the same connection, not by a new download later.
    func testMissedFirstChunksAreAskedForAgainFromTheFirstMissing() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        XCTAssertEqual(take([chunk(from: 4, count: 7)], &read, &history), .wait)
        XCTAssertEqual(read.quiet(history), .askForLog(start: 1, end: total))
        XCTAssertEqual(read.askings, 2)
        XCTAssertEqual(take([chunk(from: 1, count: 10)], &read, &history), .end(.complete))
        XCTAssertTrue(history.canBeKept(wholeOnly: false))
    }

    /// A sensor that sends nothing at all is not asked again and again: an asking that brought nothing ends it.
    func testAnAskingThatBroughtNothingEndsTheParameter() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        let history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        XCTAssertEqual(read.quiet(history), .end(.quiet))
        XCTAssertEqual(read.askings, 1)
    }

    func testAskingsAreCapped() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        var step = read.notificationState(isNotifying: true, refused: false, history: history)
        var start = 1
        while case .askForLog = step {
            // Each asking brings one more reading, never the whole log.
            _ = take([chunk(from: start, count: 1)], &read, &history)
            start += 1
            step = read.quiet(history)
        }
        XCTAssertEqual(step, .end(.quiet))
        XCTAssertEqual(read.askings, AranetV1LogRead.askingsPerParameter)
        XCTAssertFalse(history.canBeKept(wholeOnly: false), "short on CO2: refused, so the reading keeps waiting (audit H5)")
    }

    // MARK: Disconnects

    func testADisconnectMidReadEndsTheDownload() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        _ = take([chunk(from: 1, count: 4)], &read, &history)
        XCTAssertEqual(read.disconnected(), .end(.disconnected))
        XCTAssertTrue(AranetV1LogRead.End.disconnected.endsTheDownload)
        XCTAssertEqual(read.quiet(history), .end(.disconnected), "nothing is asked over a connection that is gone")
        XCTAssertFalse(read.accepts(chunk(from: 5, count: 6)))
        XCTAssertEqual(read.askings, 1)
    }

    func testADisconnectBeforeTheConfirmationAsksNothing() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertEqual(read.disconnected(), .end(.disconnected))
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: history()), .wait)
        XCTAssertEqual(read.askings, 0)
    }

    func testOnlyADisconnectEndsTheWholeDownload() {
        for end in [AranetV1LogRead.End.complete, .quiet, .notificationsRefused, .notificationsNeverOn, .outOfTime] {
            XCTAssertFalse(end.endsTheDownload, "\(end): the parameter ends, the download decides what to keep")
        }
    }

    // MARK: Partial history, then a retry, with live CO2 held

    /// A short first download is refused and touches nothing; the retry brings the whole log, and the readings seen
    /// in passing at other times stay as they were.
    func testAPartialReadThenARetryKeepsTheLiveCO2() {
        let start = CO2ReadingsTests.t0
        let live = [
            CO2ReadingsTests.reading(15 * 60, co2: 840),
            CO2ReadingsTests.reading(15 * 60 + 40, co2: 852),
        ]

        // The first try: notifications came late, the first chunks were missed, and the second asking got nothing.
        var first = history()
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        XCTAssertEqual(read.notificationState(isNotifying: false, refused: false, history: first), .wait)
        XCTAssertEqual(read.notificationState(isNotifying: true, refused: false, history: first), .askForLog(start: 1, end: total))
        _ = take([chunk(from: 6, count: 5)], &read, &first)
        XCTAssertEqual(read.quiet(first), .askForLog(start: 1, end: total))
        XCTAssertEqual(read.quiet(first), .end(.quiet))
        XCTAssertFalse(first.canBeKept(wholeOnly: false), "short on CO2, so nothing of it is kept")

        // The retry brings the whole log.
        var second = history()
        var retry = AranetV1LogRead(parameter: .co2, totalReadings: total)
        _ = retry.notificationState(isNotifying: true, refused: false, history: second)
        XCTAssertEqual(take([chunk(from: 1, count: 10, value: 600)], &retry, &second), .end(.complete))
        XCTAssertTrue(second.canBeKept(wholeOnly: false))
        let now = start.addingTimeInterval(Double((total - 1) * 60 + 5))
        let log = second.entries(now: now).map { CO2Reading($0, sensorID: "Aranet4 12345") }
        XCTAssertEqual(log.count, total)

        let added = CO2ReadingsJoin.notYetHeld(log, existing: live)
        XCTAssertEqual(added.count, total, "the live readings don't keep the log out")
        let joined = CO2ReadingsJoin.joined(live + added)
        XCTAssertEqual(joined.filter { $0.source == .live }.map(\.co2PPM), [840, 852], "the live CO2 far from every log reading stays")
        XCTAssertTrue(joined.allSatisfy { $0.co2PPM != nil }, "no reading lost its CO2")
    }

    /// Temperature's notifications never came on after the whole CO2 arrived: an ordinary read keeps the CO2, the
    /// setup read before an interval change (which needs everything) refuses it.
    func testNotificationsNeverOnForTemperatureKeepTheWholeCO2() {
        var history = history()
        var co2 = AranetV1LogRead(parameter: .co2, totalReadings: total)
        _ = co2.notificationState(isNotifying: true, refused: false, history: history)
        XCTAssertEqual(take([chunk(from: 1, count: 10)], &co2, &history), .end(.complete))
        var temperature = AranetV1LogRead(parameter: .temperature, totalReadings: total)
        XCTAssertEqual(temperature.subscriptionTimedOut(isNotifyingNow: false, history: history), .end(.notificationsNeverOn))
        XCTAssertTrue(history.canBeKept(wholeOnly: false))
        XCTAssertFalse(history.canBeKept(wholeOnly: true))
    }

    // MARK: Fix round 1 (review 1, M3 and M6)

    /// The sensor's "that was all" (a chunk with no values, or one that starts past the end, as the community client
    /// reads it) asks again at once, without the 15 second quiet.
    func testTheEndOfLogPacketAsksAgainAtOnce() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        XCTAssertEqual(read.take([chunk(from: 3, count: 8)], into: &history), .wait)
        XCTAssertEqual(read.take([chunk(from: 11, count: 0)], into: &history), .askForLog(start: 1, end: total))
        XCTAssertEqual(read.askings, 2)
        XCTAssertEqual(read.take([chunk(from: 1, count: 2)], into: &history), .end(.complete))
    }

    func testAnEndOfLogPacketWithValuesInTheSameBatchStillCounts() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        let end = AranetHistoryChunk(parameter: .co2, intervalSeconds: nil, totalReadings: nil, ageSeconds: nil, start: total + 1, values: [7])
        XCTAssertTrue(read.isEndOfLog(end), "a start past the end is the end too")
        XCTAssertEqual(read.take([chunk(from: 5, count: 6), end], into: &history), .askForLog(start: 1, end: total))
        XCTAssertEqual(history.received(.co2), 6, "nothing past the end is kept")
    }

    /// An end packet that comes before this asking brought anything may be the last asking's, late: it is let go and
    /// the quiet decides, so it never ends a re-ask before it starts.
    func testAnEndOfLogPacketBeforeAnyNewReadingIsLetGo() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        XCTAssertEqual(read.take([chunk(from: 3, count: 8), chunk(from: 11, count: 0)], into: &history), .askForLog(start: 1, end: total))
        XCTAssertEqual(read.take([chunk(from: 11, count: 0)], into: &history), .wait)
        XCTAssertEqual(read.askings, 2)
    }

    func testTheEndOfLogPacketOfAnotherParameterIsNotThisOnesEnd() {
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total)
        var history = history()
        _ = read.notificationState(isNotifying: true, refused: false, history: history)
        XCTAssertFalse(read.isEndOfLog(chunk(.temperature, from: 11, count: 0)))
        XCTAssertEqual(read.take([chunk(from: 3, count: 8), chunk(.temperature, from: 11, count: 0)], into: &history), .wait)
    }

    /// One time limit for the whole parameter, the wait for "on" and every asking, so a sensor that keeps sending
    /// repeats or another parameter's chunks can't hold the connection open.
    func testOneTimeLimitPerParameter() {
        let start = CO2ReadingsTests.t0
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total, startedAt: start)
        let limit = AranetV1LogRead.secondsPerParameter
        XCTAssertEqual(read.secondsLeft(now: start), limit)
        XCTAssertEqual(read.secondsLeft(now: start.addingTimeInterval(limit + 5)), 0)
        XCTAssertNil(read.outOfTime(now: start.addingTimeInterval(limit - 1)))
        _ = read.notificationState(isNotifying: true, refused: false, history: history())
        XCTAssertEqual(read.outOfTime(now: start.addingTimeInterval(limit)), .end(.outOfTime))
        XCTAssertFalse(AranetV1LogRead.End.outOfTime.endsTheDownload, "the download keeps or refuses what came")
        XCTAssertFalse(read.accepts(chunk(from: 1, count: 3)))
        XCTAssertEqual(read.outOfTime(now: start.addingTimeInterval(limit * 2)), .end(.outOfTime))
    }

    func testTheTimeLimitDoesNotOverrideAnEnd() {
        let start = CO2ReadingsTests.t0
        var read = AranetV1LogRead(parameter: .co2, totalReadings: total, startedAt: start)
        _ = read.disconnected()
        XCTAssertEqual(read.outOfTime(now: start.addingTimeInterval(AranetV1LogRead.secondsPerParameter + 1)), .end(.disconnected))
    }

    func testTheTimeLimitLeavesRoomForAWholeLog() {
        // A full log of 2016 readings comes in well under a minute on an ordinary link.
        XCTAssertGreaterThanOrEqual(AranetV1LogRead.secondsPerParameter, 120)
        XCTAssertLessThanOrEqual(AranetV1LogRead.secondsPerParameter, 300)
    }

    // MARK: The flight recorder

    func testEachEndHasAPlainLogLine() {
        let ends: [AranetV1LogRead.End] = [.complete, .quiet, .notificationsRefused, .notificationsNeverOn, .disconnected, .outOfTime]
        let lines = ends.map(\.logLine)
        XCTAssertEqual(Set(lines).count, ends.count)
        for line in lines {
            XCTAssertFalse(line.isEmpty)
            XCTAssertFalse(line.contains("\u{2014}"))
        }
    }
}
