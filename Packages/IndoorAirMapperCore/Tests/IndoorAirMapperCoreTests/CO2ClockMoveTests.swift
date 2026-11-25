import XCTest
@testable import IndoorAirMapperCore

/// Audit SENS-8: a reading's times hang on the iPad's clock at the start, at each sighting and at the log's download.
/// A clock set by hand (or a large correction) between them puts the sensor's minutes in the wrong place against the
/// start. The reading keeps a mark of the iPad's steady clock (seconds since the iPad started, counting sleep) beside its
/// start; at the stop and at each log download the two clocks are compared, and a move of more than a minute is kept
/// and refuses the air exchange with its own reason, instead of a number worked out from misplaced minutes.
final class CO2ClockMoveTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(mark: CO2ClockMark?) -> CO2Session {
        var session = CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
        session.startClock = mark
        return session
    }

    func testAClockSetBackAnHourDuringTheReadingIsKept() {
        let running = session(mark: CO2ClockMark(boot: "A", seconds: 1_000))
        // Two hours went by on the steady clock; the wall clock says one.
        let noted = running.notingClock(at: start.addingTimeInterval(3_600), mark: CO2ClockMark(boot: "A", seconds: 8_200))
        XCTAssertEqual(try XCTUnwrap(noted.clockMovedSeconds), -3_600, accuracy: 1)
        XCTAssertTrue(noted.clockWasMoved)
    }

    func testASmallDifferenceIsNotAMove() {
        let running = session(mark: CO2ClockMark(boot: "A", seconds: 1_000))
        let noted = running.notingClock(at: start.addingTimeInterval(7_230), mark: CO2ClockMark(boot: "A", seconds: 8_200))
        XCTAssertNil(noted.clockMovedSeconds, "half a minute is within what the minutes allow")
        XCTAssertFalse(noted.clockWasMoved)
    }

    func testARestartOrNoMarkTellsNothing() {
        let running = session(mark: CO2ClockMark(boot: "A", seconds: 1_000))
        XCTAssertNil(running.notingClock(at: start.addingTimeInterval(3_600), mark: CO2ClockMark(boot: "B", seconds: 8_200)).clockMovedSeconds,
                     "the steady clock starts again when the iPad restarts")
        XCTAssertNil(running.notingClock(at: start.addingTimeInterval(3_600), mark: nil).clockMovedSeconds)
        XCTAssertNil(session(mark: nil).notingClock(at: start.addingTimeInterval(3_600), mark: CO2ClockMark(boot: "A", seconds: 8_200)).clockMovedSeconds,
                     "a reading started by an older build has no mark")
        XCTAssertNil(running.notingClock(at: start.addingTimeInterval(3_600), mark: CO2ClockMark(boot: "A", seconds: 10)).clockMovedSeconds,
                     "a steady clock behind the start's is another start of the iPad")
    }

    func testTheLargestMoveStaysAndAReadLogIsLeftAlone() {
        var running = session(mark: CO2ClockMark(boot: "A", seconds: 1_000))
        running = running.notingClock(at: start.addingTimeInterval(3_600), mark: CO2ClockMark(boot: "A", seconds: 8_200))
        running = running.notingClock(at: start.addingTimeInterval(7_200 + 600), mark: CO2ClockMark(boot: "A", seconds: 8_800))
        XCTAssertEqual(try XCTUnwrap(running.clockMovedSeconds), -3_600, accuracy: 1, "a clock put right again doesn't undo the misplaced minutes")
        var read = session(mark: CO2ClockMark(boot: "A", seconds: 1_000))
        read.stoppedAt = start.addingTimeInterval(3_600)
        read.logReadAt = start.addingTimeInterval(3_700)
        XCTAssertNil(read.notingClock(at: start.addingTimeInterval(90_000), mark: CO2ClockMark(boot: "A", seconds: 4_700)).clockMovedSeconds,
                     "once the log is in, a later change of the clock moves none of its minutes")
    }

    func testAMovedClockRefusesTheAirExchangeWithItsOwnReason() throws {
        let minutes = (0..<180).map { index -> CO2SessionMinute in
            let time = start.addingTimeInterval(Double(index * 60))
            return CO2SessionMinute(index: index, start: time, reading: CO2Reading(time: time, co2PPM: 1_200 - index * 3, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: "Aranet4 12345", source: .history), flags: [])
        }
        XCTAssertEqual(CO2AirRules.whyNot(minutes: minutes, volumeCubicMeters: nil, clockMovedSeconds: -3_600), .clockChanged,
                       "first: a scan of the room can't put this right")
        XCTAssertNotEqual(CO2AirRules.whyNot(minutes: minutes, volumeCubicMeters: 75, clockMovedSeconds: nil), .clockChanged)
        var moved = session(mark: nil)
        moved.stoppedAt = start.addingTimeInterval(180 * 60)
        moved.clockMovedSeconds = -3_600
        let air = CO2SessionAir(peopleChanges: [.init(at: start, people: 0)])
        XCTAssertThrowsError(try CO2AirRules.estimate(session: moved, minutes: minutes, air: air, volumeCubicMeters: 75)) {
            XCTAssertEqual($0 as? CO2AirRules.Refusal, .clockChanged)
        }
        XCTAssertEqual(CO2SessionText.whyNotLine(.clockChanged, minutes: minutes), CO2SessionText.whyNotClockChanged)
        XCTAssertEqual(CO2SessionText.refusalLine(.clockChanged), CO2SessionText.whyNotClockChanged)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.whyNotClockChanged))
    }

    func testOlderFilesReadAndTheMarksAreSaved() throws {
        let older = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","roomID":"6F9619FF-8B86-D011-B42D-00C04FC964FE","sensorID":"Aranet4 12345","purpose":"spot-reading","startedAt":1800000000,"placement":{},"notes":""}"#
        let decoded = try JSONDecoder().decode(CO2Session.self, from: Data(older.utf8))
        XCTAssertNil(decoded.startClock)
        XCTAssertNil(decoded.clockMovedSeconds)
        var marked = session(mark: CO2ClockMark(boot: "A", seconds: 1_000))
        marked.clockMovedSeconds = -3_600
        let again = try JSONDecoder().decode(CO2Session.self, from: JSONEncoder().encode(marked))
        XCTAssertEqual(again, marked)
    }

    func testTheIPadsSteadyClockCanBeRead() throws {
        let first = try XCTUnwrap(CO2ClockMark.current())
        let second = try XCTUnwrap(CO2ClockMark.current())
        XCTAssertEqual(first.boot, second.boot)
        XCTAssertFalse(first.boot.isEmpty)
        XCTAssertGreaterThan(first.seconds, 0)
        XCTAssertGreaterThanOrEqual(second.seconds, first.seconds)
    }
}
