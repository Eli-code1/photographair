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
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheLineHasTheColumnsOfTheBrief() {
        XCTAssertEqual(CO2ReadingsFile.header, "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source,session")
        XCTAssertEqual(CO2ReadingsFile.line(Self.reading(0)), "2026-10-14T17:46:40Z,612,20.75,53.0,1012.3,Aranet4 12345,live,")
        let empty = CO2Reading(time: Self.t0, co2PPM: nil, temperatureCelsius: nil, humidityPercent: nil, pressureHPa: nil, sensorID: "Aranet4 1", source: .history)
        XCTAssertEqual(CO2ReadingsFile.line(empty), "2026-10-14T17:46:40Z,,,,,Aranet4 1,history,")
        XCTAssertEqual(CO2ReadingsFile.csv([]), CO2ReadingsFile.header + "\r\n")
        XCTAssertTrue(CO2ReadingsFile.csv([Self.reading(0)]).hasSuffix(",live,\r\n"))
    }

    /// Task 89: the session column holds the session's id; empty outside any session.
    func testTheSessionColumn() {
        let id = UUID(uuidString: "6F1C2A10-0000-4000-8000-000000000089")!
        var reading = Self.reading(0)
        reading.session = .session(id)
        XCTAssertEqual(CO2ReadingsFile.line(reading), "2026-10-14T17:46:40Z,612,20.75,53.0,1012.3,Aranet4 12345,live,6F1C2A10-0000-4000-8000-000000000089")
        XCTAssertEqual(CO2ReadingsFile.parse(CO2ReadingsFile.csv([reading, Self.reading(60)])).map(\.session), [.session(id), .none])
        XCTAssertEqual(reading.session.id, id)
        XCTAssertNil(CO2ReadingSession.none.id)
        XCTAssertNil(CO2ReadingSession.beforeGuidedSessions.id)
    }

    /// Task 89: a file of build 72 (seven columns) is kept; its readings are marked "before guided sessions".
    func testAReadingsFileOfBuild72IsKeptAndMarked() throws {
        let folder = try directory("build72")
        let old = "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source\r\n2026-10-14T17:46:40Z,612,20.75,53.0,1012.3,Aranet4 12345,history\r\n2026-10-14T17:47:40Z,615,20.75,53.0,1012.3,Aranet4 12345,live\r\n"
        try Data(old.utf8).write(to: folder.appendingPathComponent(CO2ReadingsFile.fileName))
        let readings = try CO2ReadingsFile.load(from: folder)
        XCTAssertEqual(readings.count, 2)
        XCTAssertEqual(readings.map(\.session), [.beforeGuidedSessions, .beforeGuidedSessions])
        XCTAssertTrue(try CO2ReadingsFile.markOlderReadings(in: folder))
        let text = try String(contentsOf: folder.appendingPathComponent(CO2ReadingsFile.fileName), encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(CO2ReadingsFile.header + "\r\n"), text)
        XCTAssertTrue(text.contains(",history,before guided sessions\r\n"), text)
        XCTAssertEqual(try CO2ReadingsFile.load(from: folder), readings, "nothing lost, the order kept")
        XCTAssertFalse(try CO2ReadingsFile.markOlderReadings(in: folder), "once is enough")
        XCTAssertFalse(try CO2ReadingsFile.markOlderReadings(in: try directory("none")), "no file, nothing to mark")
        XCTAssertEqual(CO2ReadingsFile.upgraded(old), text)
    }

    func testTheFileReadsBackAsItWasWritten() {
        let readings = [Self.reading(0), Self.reading(60, co2: nil, source: .history, sensor: "Aranet4, odd \"name\"")]
        let parsed = CO2ReadingsFile.parse(CO2ReadingsFile.csv(readings))
        XCTAssertEqual(parsed, readings)
        XCTAssertEqual(CO2ReadingsFile.parse("rubbish\r\n" + CO2ReadingsFile.header + "\r\n2026-10-14T17:46:40Z,612,,,,Aranet4 12345,live\r\nbroken,line\r\n").count, 1)
    }

    /// A damaged file with "nan" or "inf" in a number column read as a number no JSON can hold, so the
    /// room's CO2Readings rows could not be written and the upload stopped at that room on every run. Such
    /// a value now reads as no value, as the app writes one.
    func testANumberThatIsNotARealNumberReadsAsNoValue() throws {
        let id = UUID(uuidString: "6F1C2A10-0000-4000-8000-000000000089")!
        let line = "2026-10-14T17:46:40Z,612,nan,inf,-inf,Aranet4 12345,live," + id.uuidString
        let readings = CO2ReadingsFile.parse(CO2ReadingsFile.header + "\r\n" + line + "\r\n")
        XCTAssertEqual(readings.count, 1)
        XCTAssertNil(readings.first?.temperatureCelsius)
        XCTAssertNil(readings.first?.humidityPercent)
        XCTAssertNil(readings.first?.pressureHPa)
        let rows = SyncRows.co2ReadingRows(readings, roomID: id, sentAt: Self.t0)
        XCTAssertNoThrow(try SyncRows.insertBody(list: .co2Readings, rows: rows))
    }

    /// A damaged file can hold any whole number for CO2. The chart's scale and the breath check subtract and round
    /// them as whole numbers, which stops the app on an overflow, so a value the sensor can't report reads as none.
    func testACO2TheSensorCannotReportReadsAsNoValue() throws {
        let lines = ["2026-10-14T17:46:40Z,9000000000000000000,21.00,40.0,1000.0,Aranet4 12345,live,",
                     "2026-10-14T17:47:40Z,-5,21.00,40.0,1000.0,Aranet4 12345,live,",
                     "2026-10-14T17:48:40Z,612,21.00,40.0,1000.0,Aranet4 12345,live,"]
        let readings = CO2ReadingsFile.parse(CO2ReadingsFile.header + "\r\n" + lines.joined(separator: "\r\n") + "\r\n")
        XCTAssertEqual(readings.map(\.co2PPM), [nil, nil, 612], "the rest of each line still reads")
        XCTAssertEqual(CO2ChartRules.yDomain(ppm: readings.compactMap(\.co2PPM)), 500...700)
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

    /// Audit CO2UI-6: one announced reading a minute read the whole file three times on the main thread. The append
    /// hands back what the file now holds, so the screen doesn't read it again.
    func testAppendingHandsBackWhatTheFileHolds() throws {
        let folder = try directory("appending")
        let first = try CO2ReadingsFile.appending([Self.reading(0), Self.reading(60)], to: folder)
        XCTAssertEqual(first.added, 2)
        XCTAssertEqual(first.all, try CO2ReadingsFile.load(from: folder))
        let second = try CO2ReadingsFile.appending([Self.reading(60), Self.reading(120, co2: nil, source: .history)], to: folder)
        XCTAssertEqual(second.added, 1)
        XCTAssertEqual(second.all, try CO2ReadingsFile.load(from: folder))
        XCTAssertEqual(second.all.count, 3)
    }

    /// Review of task 92, M3: log times of two downloads land on the same second about half the time, and the file's
    /// check by sensor and second kept the row with CO2 out behind the empty one.
    func testARowWithoutCO2DoesNotKeepOutTheSameSecondWithCO2() throws {
        let empty = Self.reading(0, co2: nil, source: .history)
        let full = Self.reading(0, co2: 700, source: .history)
        XCTAssertEqual(CO2ReadingsFile.additions(to: [empty], adding: [full]), [full])
        XCTAssertEqual(CO2ReadingsFile.additions(to: [full], adding: [empty]), [], "an empty one never joins a full one")
        XCTAssertEqual(CO2ReadingsFile.additions(to: [empty], adding: [Self.reading(0, co2: nil, source: .history)]), [])
        let folder = try directory("same-second")
        try CO2ReadingsFile.append([empty], to: folder)
        XCTAssertEqual(try CO2ReadingsFile.append([full], to: folder), 1)
        XCTAssertEqual(CO2ReadingsJoin.joined(try CO2ReadingsFile.load(from: folder)).map(\.co2PPM), [700])
    }

    /// Audit SENS-7: the file was written again from what this build could parse, so a row it can't read (a later
    /// build's column, a hand edit) was gone after the next reading.
    func testARowThisBuildCannotReadStaysWhenAReadingIsAdded() throws {
        let folder = try directory("unreadable")
        try CO2ReadingsFile.append([Self.reading(0)], to: folder)
        let url = folder.appendingPathComponent(CO2ReadingsFile.fileName)
        let odd = "2026-11-24T10:00:00Z,700,21.00,40.0,1000.0,Aranet4 12345,history,,extra"
        try Data((String(decoding: try Data(contentsOf: url), as: UTF8.self) + odd + "\r\n").utf8).write(to: url)
        XCTAssertEqual(try CO2ReadingsFile.append([Self.reading(60)], to: folder), 1)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(text.contains(odd), text)
        XCTAssertEqual(try CO2ReadingsFile.load(from: folder).count, 2)
        XCTAssertTrue(text.hasSuffix("\r\n"))
    }

    func testTimesWriteAndReadBackTheSameWithTheSharedFormatter() {
        let readings = (0..<200).map { Self.reading(Double($0) * 61) }
        XCTAssertEqual(CO2ReadingsFile.parse(CO2ReadingsFile.csv(readings)), readings)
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

    func testTheWordsOfTheSensor() {
        XCTAssertEqual(CO2SensorText.liveValue(co2PPM: 612, ageSeconds: 130), "612 ppm, 2 min ago")
        XCTAssertEqual(CO2SensorText.liveValue(co2PPM: nil, ageSeconds: nil), "not seen yet")
        XCTAssertEqual(CO2SensorText.liveValue(co2PPM: nil, ageSeconds: 5), "just now")
        XCTAssertEqual(CO2SensorText.ago(seconds: 7200), "2 h ago")
        XCTAssertEqual(CO2SensorText.ago(seconds: 90000), "1 day ago")
        XCTAssertEqual(CO2SensorText.inRangeValue(co2PPM: 612, sharesReadings: true), "612 ppm")
        XCTAssertEqual(CO2SensorText.inRangeValue(co2PPM: nil, sharesReadings: false), "no reading yet")
        // Build 87: the start sheet says which sensors the app reads, the one kind it's tested with.
        XCTAssertEqual(CO2SensorText.supportedSensors, "PhotographAir reads Aranet4 CO2 sensors, the kind it's tested with.")
        XCTAssertTrue(AppMessage.roomCO2Sensor.texts.contains(CO2SensorText.supportedSensors))
        for text in [CO2SensorText.bluetoothOff, CO2SensorText.bluetoothRefused, CO2SensorText.noneInRange, CO2SensorText.supportedSensors] {
            XCTAssertFalse(text.lowercased().contains("protocol") || text.lowercased().contains("gatt") || text.lowercased().contains("peripheral"), text)
        }
    }
}
