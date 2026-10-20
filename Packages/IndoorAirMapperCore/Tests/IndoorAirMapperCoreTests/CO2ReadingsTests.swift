import XCTest
@testable import IndoorAirMapperCore

/// Task 82: the per room file co2-readings.csv, append only, and the rule that joins the sensor's
/// log with what the iPad saw in passing.
final class CO2ReadingsTests: XCTestCase {
    static let t0 = Date(timeIntervalSince1970: 1_792_000_000)

    static func reading(_ offset: TimeInterval, co2: Int? = 612, source: CO2ReadingSource = .live, sensor: String = "Aranet4 12345") -> CO2Reading {
        CO2Reading(time: t0.addingTimeInterval(offset), co2PPM: co2, temperatureCelsius: 20.75, humidityPercent: 53, pressureHPa: 1012.3, sensorID: sensor, source: source)
    }

    private func directory(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("co2-readings-" + name + "-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testTheLineHasTheColumnsOfTheBrief() {
        XCTAssertEqual(CO2ReadingsFile.header, "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source")
        XCTAssertEqual(CO2ReadingsFile.line(Self.reading(0)), "2026-10-14T17:46:40Z,612,20.75,53.0,1012.3,Aranet4 12345,live")
        let empty = CO2Reading(time: Self.t0, co2PPM: nil, temperatureCelsius: nil, humidityPercent: nil, pressureHPa: nil, sensorID: "Aranet4 1", source: .history)
        XCTAssertEqual(CO2ReadingsFile.line(empty), "2026-10-14T17:46:40Z,,,,,Aranet4 1,history")
        XCTAssertEqual(CO2ReadingsFile.csv([]), CO2ReadingsFile.header + "\r\n")
        XCTAssertTrue(CO2ReadingsFile.csv([Self.reading(0)]).hasSuffix(",live\r\n"))
    }

    func testTheFileReadsBackAsItWasWritten() {
        let readings = [Self.reading(0), Self.reading(60, co2: nil, source: .history, sensor: "Aranet4, odd \"name\"")]
        let parsed = CO2ReadingsFile.parse(CO2ReadingsFile.csv(readings))
        XCTAssertEqual(parsed, readings)
        XCTAssertEqual(CO2ReadingsFile.parse("rubbish\r\n" + CO2ReadingsFile.header + "\r\n2026-10-14T17:46:40Z,612,,,,Aranet4 12345,live\r\nbroken,line\r\n").count, 1)
    }

    func testAppendIsAppendOnlyAndDeduplicatedBySensorAndTime() throws {
        let folder = try directory("append")
        XCTAssertEqual(try CO2ReadingsFile.load(from: folder), [])
        XCTAssertEqual(try CO2ReadingsFile.append([Self.reading(0), Self.reading(60), Self.reading(60)], to: folder), 2)
        XCTAssertEqual(try CO2ReadingsFile.append([Self.reading(60), Self.reading(120, source: .history), Self.reading(60, sensor: "Aranet4 99999")], to: folder), 2)
        let readings = try CO2ReadingsFile.load(from: folder)
        XCTAssertEqual(readings.map(\.time.timeIntervalSince1970), [1_792_000_000, 1_792_000_060, 1_792_000_120, 1_792_000_060])
        XCTAssertEqual(readings.map(\.source), [.live, .live, .history, .live])
        let text = try String(contentsOf: folder.appendingPathComponent(CO2ReadingsFile.fileName), encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\r\n").count, 6, "header, four rows, the last line ending")
        XCTAssertEqual(try CO2ReadingsFile.append([], to: folder), 0)
        XCTAssertEqual(try CO2ReadingsFile.append([], to: try directory("empty")), 0, "nothing to add makes no file")
    }

    func testTheSameSecondOfAnotherSensorIsAnotherReading() {
        let added = CO2ReadingsFile.additions(to: [Self.reading(0)], adding: [Self.reading(0, sensor: "Aranet4 2"), Self.reading(0, co2: 700)])
        XCTAssertEqual(added.map(\.sensorID), ["Aranet4 2"])
    }

    func testTheLogWinsOverAReadingSeenInPassingWithinThirtySeconds() {
        let live = [Self.reading(3), Self.reading(65), Self.reading(400)]
        let history = [Self.reading(0, source: .history), Self.reading(60, source: .history), Self.reading(120, source: .history)]
        let joined = CO2ReadingsJoin.joined(live + history)
        XCTAssertEqual(joined.map(\.time.timeIntervalSince1970), [1_792_000_000, 1_792_000_060, 1_792_000_120, 1_792_000_400])
        XCTAssertEqual(joined.map(\.source), [.history, .history, .history, .live])
        let otherSensor = Self.reading(3, sensor: "Aranet4 2")
        XCTAssertTrue(CO2ReadingsJoin.joined(history + [otherSensor]).contains(otherSensor), "another sensor's reading stays")
    }

    func testANewMeasurementIsThirtySecondsOrMoreAfterTheLast() {
        XCTAssertTrue(CO2ReadingsJoin.isNewMeasurement(lastTime: nil, time: Self.t0))
        XCTAssertFalse(CO2ReadingsJoin.isNewMeasurement(lastTime: Self.t0, time: Self.t0.addingTimeInterval(2)))
        XCTAssertTrue(CO2ReadingsJoin.isNewMeasurement(lastTime: Self.t0, time: Self.t0.addingTimeInterval(60)))
    }

    func testTheSummaryCountsTheJoinedSeries() {
        let summary = CO2ReadingsSummary([Self.reading(3), Self.reading(0, source: .history), Self.reading(600)])
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.first, Self.t0)
        XCTAssertEqual(summary.last, Self.t0.addingTimeInterval(600))
        XCTAssertEqual(CO2ReadingsSummary([]), CO2ReadingsSummary([]))
        XCTAssertNil(CO2ReadingsSummary([]).first)
    }

    func testAReadingFromTheSensorTakesItsTimeFromTheAge() throws {
        let aranet = AranetReading(co2PPM: 612, temperatureCelsius: 20.75, humidityPercent: 53, pressureHPa: 1012.3, batteryPercent: 90, statusColor: 1, intervalSeconds: 60, ageSeconds: 16)
        let reading = try XCTUnwrap(CO2Reading(aranet, sensorID: "Aranet4 12345", now: Self.t0.addingTimeInterval(16.9)))
        XCTAssertEqual(reading.time, Self.t0)
        XCTAssertEqual(reading.source, .live)
        XCTAssertNil(CO2Reading(AranetReading(co2PPM: 1, temperatureCelsius: nil, humidityPercent: nil, pressureHPa: nil, batteryPercent: 1, statusColor: 1, intervalSeconds: nil, ageSeconds: nil), sensorID: "x", now: Self.t0))
        let entry = AranetHistoryEntry(time: Self.t0, co2PPM: 700, temperatureCelsius: nil, humidityPercent: nil, pressureHPa: nil)
        XCTAssertEqual(CO2Reading(entry, sensorID: "Aranet4 12345").source, .history)
    }

    func testTheChosenSensorIsAFileOfTheRoom() throws {
        let folder = try directory("chosen")
        XCTAssertNil(ChosenCO2Sensor.load(from: folder))
        let chosen = ChosenCO2Sensor(sensorID: "Aranet4 12345", peripheralID: "ABC", chosenAt: Self.t0)
        try chosen.save(to: folder)
        XCTAssertEqual(ChosenCO2Sensor.load(from: folder), chosen)
        try ChosenCO2Sensor.remove(from: folder)
        XCTAssertNil(ChosenCO2Sensor.load(from: folder))
        try ChosenCO2Sensor.remove(from: folder)
    }

    func testTheScanRule() {
        XCTAssertTrue(AranetScanRules.scans(screen: .roomScreen, sensorChosen: false))
        XCTAssertFalse(AranetScanRules.scans(screen: .cameraScreen(secondsSinceCameraStarted: 100), sensorChosen: false))
        XCTAssertFalse(AranetScanRules.scans(screen: .cameraScreen(secondsSinceCameraStarted: 14), sensorChosen: true))
        XCTAssertTrue(AranetScanRules.scans(screen: .cameraScreen(secondsSinceCameraStarted: 15), sensorChosen: true))
        XCTAssertFalse(AranetScanRules.scans(screen: .none, sensorChosen: true))
    }

    func testTheWordsOfTheRow() {
        XCTAssertEqual(CO2SensorText.chosenValue(name: "Aranet4 12345", co2PPM: 612, ageSeconds: 130), "Aranet4 12345, 612 ppm, 2 min ago")
        XCTAssertEqual(CO2SensorText.chosenValue(name: "Aranet4 12345", co2PPM: nil, ageSeconds: nil), "Aranet4 12345, not seen yet")
        XCTAssertEqual(CO2SensorText.chosenValue(name: "Aranet4 12345", co2PPM: nil, ageSeconds: 5), "Aranet4 12345, just now")
        XCTAssertEqual(CO2SensorText.ago(seconds: 7200), "2 h ago")
        XCTAssertEqual(CO2SensorText.ago(seconds: 90000), "1 day ago")
        XCTAssertEqual(CO2SensorText.historyValue(count: 0, sinceText: nil), "No readings yet")
        XCTAssertEqual(CO2SensorText.historyValue(count: 1, sinceText: "Oct 19, 9:14 AM"), "1 reading since Oct 19, 9:14 AM")
        XCTAssertEqual(CO2SensorText.historyValue(count: 612, sinceText: "Oct 19, 9:14 AM"), "612 readings since Oct 19, 9:14 AM")
        XCTAssertEqual(CO2SensorText.inRangeValue(co2PPM: 612, sharesReadings: true), "612 ppm")
        XCTAssertEqual(CO2SensorText.inRangeValue(co2PPM: nil, sharesReadings: false), CO2SensorText.noReadingsShared)
        for text in [CO2SensorText.rowTitle, CO2SensorText.bluetoothOff, CO2SensorText.bluetoothRefused, CO2SensorText.noneInRange, CO2SensorText.logNotRead] {
            XCTAssertFalse(text.lowercased().contains("protocol") || text.lowercased().contains("gatt") || text.lowercased().contains("peripheral"), text)
        }
    }
}
