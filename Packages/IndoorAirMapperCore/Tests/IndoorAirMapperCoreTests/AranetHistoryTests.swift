import XCTest
@testable import IndoorAirMapperCore

/// Task 82: the sensor's log as the Python `aranet4` client downloads it: the commands of
/// `_get_records_v2` and `_get_records_v1` (their comments give the example bytes), the chunk
/// headers `<BHHHHB` and `<BHB`, and the times of `_log_times` (tests/test_values.py, test_log_times_1).
final class AranetHistoryTests: XCTestCase {
    func testTheCommandsAreTheClientsExampleBytes() {
        // "Request command: b"\x61\x04\xde\x01" for co2 from start at 478"
        XCTAssertEqual(Array(AranetHistoryCommand.v2(.co2, start: 478)), [0x61, 0x04, 0xde, 0x01])
        XCTAssertEqual(Array(AranetHistoryCommand.v2(.temperature)), [0x61, 0x01, 0x01, 0x00])
        // "Request command: b"\x82\x01\x00\x00\x01\x00\xe0\x07" for temperature from start at 1 and ending 2016"
        XCTAssertEqual(Array(AranetHistoryCommand.v1(.temperature, start: 1, end: 2016)), [0x82, 0x01, 0x00, 0x00, 0x01, 0x00, 0xe0, 0x07])
        XCTAssertEqual(Array(AranetHistoryCommand.v2(.co2, start: 0)), [0x61, 0x04, 0x01, 0x00], "the log counts from 1")
        // Task 140, review 1 M2: "b"\x82\x04\x00\x00\xde\x01\x3d\x05" for co2 from start at 478 and end 1341", the
        // layout a re-ask of the V1 log uses.
        XCTAssertEqual(Array(AranetHistoryCommand.v1(.co2, start: 478, end: 1341)), [0x82, 0x04, 0x00, 0x00, 0xde, 0x01, 0x3d, 0x05])
    }

    func testAV2ChunkHasTheHeaderAndTheValues() throws {
        // param 4 (CO2), interval 300, total 13, age 20, start 1, count 3; values 600, 612, invalid.
        let bytes: [UInt8] = [0x04, 0x2c, 0x01, 0x0d, 0x00, 0x14, 0x00, 0x01, 0x00, 0x03, 0x58, 0x02, 0x64, 0x02, 0x05, 0x80]
        let chunk = try XCTUnwrap(AranetHistoryChunk.decodeV2(Data(bytes)))
        XCTAssertEqual(chunk.parameter, .co2)
        XCTAssertEqual(chunk.intervalSeconds, 300)
        XCTAssertEqual(chunk.totalReadings, 13)
        XCTAssertEqual(chunk.ageSeconds, 20)
        XCTAssertEqual(chunk.start, 1)
        XCTAssertEqual(chunk.values, [600, 612, 0x8005])
    }

    func testHumidityIsOneBytePerValueAndAPartValueIsDropped() throws {
        let humidity: [UInt8] = [0x02, 0x3c, 0x00, 0x05, 0x00, 0x10, 0x00, 0x03, 0x00, 0x02, 0x30, 0x31]
        let chunk = try XCTUnwrap(AranetHistoryChunk.decodeV2(Data(humidity)))
        XCTAssertEqual(chunk.parameter, .humidity)
        XCTAssertEqual(chunk.start, 3)
        XCTAssertEqual(chunk.values, [48, 49])
        let cut: [UInt8] = [0x04, 0x2c, 0x01, 0x0d, 0x00, 0x14, 0x00, 0x01, 0x00, 0x02, 0x58, 0x02, 0x64]
        XCTAssertEqual(try XCTUnwrap(AranetHistoryChunk.decodeV2(Data(cut))).values, [600])
        XCTAssertNil(AranetHistoryChunk.decodeV2(Data([0x04, 0x2c])))
        XCTAssertNil(AranetHistoryChunk.decodeV2(Data([0x09, 0x2c, 0x01, 0x0d, 0x00, 0x14, 0x00, 0x01, 0x00, 0x00])), "a parameter the CO2 sensor does not have")
    }

    func testAV1NotificationHasTheShortHeader() throws {
        let chunk = try XCTUnwrap(AranetHistoryChunk.decodeV1(Data([0x04, 0x05, 0x00, 0x02, 0x58, 0x02, 0x64, 0x02])))
        XCTAssertEqual(chunk.parameter, .co2)
        XCTAssertEqual(chunk.start, 5)
        XCTAssertEqual(chunk.values, [600, 612])
        XCTAssertNil(chunk.totalReadings)
    }

    func testTheTimesAreTheClients() throws {
        // test_log_times_1: 13 readings, 300 s apart, the newest 20 s before 2000-10-11 23:59:30 UTC.
        let history = AranetHistory(totalReadings: 13, intervalSeconds: 300, ageSeconds: 20)
        let formatter = ISO8601DateFormatter()
        let now = try XCTUnwrap(formatter.date(from: "2000-10-11T23:59:30Z"))
        let times = history.times(now: now)
        XCTAssertEqual(times.count, 13)
        XCTAssertEqual(times.first, formatter.date(from: "2000-10-11T22:59:10Z"))
        XCTAssertEqual(times.last, formatter.date(from: "2000-10-11T23:59:10Z"))
        XCTAssertEqual(times[1].timeIntervalSince(times[0]), 300)
    }

    func testChunksFillTheLogAndCompletenessIsPerParameter() throws {
        var history = try XCTUnwrap(AranetHistory(firstChunk: AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 4, ageSeconds: 10, start: 1, values: [600, 610])))
        XCTAssertEqual(history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 4, ageSeconds: 10, start: 1, values: [600, 610])), 2)
        XCTAssertFalse(history.isComplete(.co2))
        XCTAssertEqual(history.nextStart(.co2), 3)
        XCTAssertEqual(history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 4, ageSeconds: 10, start: 3, values: [620, 0x8000, 999])), 2, "the value past the end is dropped")
        XCTAssertTrue(history.isComplete(.co2))
        XCTAssertEqual(history.nextStart(.co2), 5)
        XCTAssertFalse(history.isComplete(.temperature))
        history.add(AranetHistoryChunk(parameter: .temperature, intervalSeconds: 60, totalReadings: 4, ageSeconds: 10, start: 2, values: [400]))
        XCTAssertEqual(history.nextStart(.temperature), 1)

        let now = Date(timeIntervalSince1970: 1_792_000_010)
        let entries = history.entries(now: now)
        // The newest slot has an invalid CO2 and no other value: the sensor was calibrating, so it is left out.
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map(\.co2PPM), [600, 610, 620])
        XCTAssertEqual(entries.map(\.temperatureCelsius), [nil, 20.0, nil])
        XCTAssertEqual(entries.map(\.time.timeIntervalSince1970), [1_791_999_820, 1_791_999_880, 1_791_999_940])
        XCTAssertNil(entries[2].humidityPercent)
        XCTAssertEqual(history.times(now: now).last, Date(timeIntervalSince1970: 1_792_000_000), "the newest reading is the age before now")
    }

    func testAnEntryWithNoValueAtAllIsLeftOut() {
        var history = AranetHistory(totalReadings: 2, intervalSeconds: 60, ageSeconds: 0)
        history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 2, ageSeconds: 0, start: 2, values: [700]))
        XCTAssertEqual(history.entries(now: Date()).map(\.co2PPM), [700])
        XCTAssertEqual(AranetHistory(totalReadings: 0, intervalSeconds: 60, ageSeconds: 0).entries(now: Date()), [])
    }

    /// Audit H5: a download whose CO2 came back short is not kept, so the reading keeps waiting for its log and the
    /// iPad asks the sensor again. A short temperature, humidity or pressure still keeps the CO2.
    func testADownloadShortOnCO2IsNotKept() {
        var history = AranetHistory(totalReadings: 3, intervalSeconds: 60, ageSeconds: 0)
        history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 3, ageSeconds: 0, start: 1, values: [600, 610]))
        for parameter in [AranetHistoryParameter.temperature, .humidity, .pressure] {
            history.add(AranetHistoryChunk(parameter: parameter, intervalSeconds: 60, totalReadings: 3, ageSeconds: 0, start: 1, values: [400, 40, 10000]))
        }
        XCTAssertFalse(history.canBeKept(wholeOnly: false))
        XCTAssertFalse(history.canBeKept(wholeOnly: true))
        history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 3, ageSeconds: 0, start: 3, values: [620]))
        XCTAssertTrue(history.canBeKept(wholeOnly: false))
        XCTAssertTrue(history.canBeKept(wholeOnly: true))
    }

    func testADownloadShortOnlyOnTheOtherValuesKeepsItsCO2() {
        var history = AranetHistory(totalReadings: 2, intervalSeconds: 60, ageSeconds: 0)
        history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: 60, totalReadings: 2, ageSeconds: 0, start: 1, values: [600, 610]))
        history.add(AranetHistoryChunk(parameter: .temperature, intervalSeconds: 60, totalReadings: 2, ageSeconds: 0, start: 1, values: [400]))
        XCTAssertTrue(history.canBeKept(wholeOnly: false))
        XCTAssertFalse(history.canBeKept(wholeOnly: true), "setup still asks for the whole log")
    }

    func testAnEmptyLogCanBeKept() {
        XCTAssertTrue(AranetHistory(totalReadings: 0, intervalSeconds: 60, ageSeconds: 0).canBeKept(wholeOnly: false))
    }
}
