import XCTest
@testable import IndoorAirMapperCore

/// Aranet says a change of interval rearranges the log on the sensor. So the log comes off the
/// sensor first, is kept, and only then does the interval change.
final class AranetSafeLogReadTests: XCTestCase {
    private enum Failure: Error { case radio, disk }

    private let log = [CO2ReadingsTests.reading(0), CO2ReadingsTests.reading(60)]

    func testOnlyAChangeOfIntervalNeedsTheLogFirst() {
        XCTAssertFalse(AranetSetup.needsLogFirst(intervalSeconds: 60))
        XCTAssertTrue(AranetSetup.needsLogFirst(intervalSeconds: 300))
        XCTAssertTrue(AranetSetup.needsLogFirst(intervalSeconds: 0))
    }

    @MainActor
    func testTheLogComesOffAndIsKeptBeforeTheIntervalIsWritten() async throws {
        var steps: [String] = []
        let log = self.log
        let result = try await AranetSetup.changeInterval(
            from: 300,
            downloadLog: { steps.append("download"); return log },
            keepLog: { steps.append("keep \($0.count)") },
            writeInterval: { steps.append("write"); return 60 }
        )
        XCTAssertEqual(steps, ["download", "keep 2", "write"])
        XCTAssertEqual(result, AranetSetup.IntervalChange(intervalSeconds: 60, readingsDownloaded: 2, refusal: nil))
    }

    @MainActor
    func testAlreadyOneMinuteMeansNoDownloadAndNoWrite() async throws {
        var steps: [String] = []
        let result = try await AranetSetup.changeInterval(
            from: 60,
            downloadLog: { steps.append("download"); return [] },
            keepLog: { _ in steps.append("keep") },
            writeInterval: { steps.append("write"); return 60 }
        )
        XCTAssertEqual(steps, [])
        XCTAssertEqual(result, AranetSetup.IntervalChange(intervalSeconds: 60, readingsDownloaded: nil, refusal: nil))
    }

    @MainActor
    func testAFailedDownloadLeavesTheIntervalAlone() async throws {
        var wrote = false
        let result = try await AranetSetup.changeInterval(
            from: 300,
            downloadLog: { throw Failure.radio },
            keepLog: { _ in XCTFail("nothing to keep") },
            writeInterval: { wrote = true; return 60 }
        )
        XCTAssertFalse(wrote)
        XCTAssertEqual(result.intervalSeconds, 300)
        XCTAssertNil(result.readingsDownloaded)
        XCTAssertNotNil(result.refusal)
    }

    /// The log is about to be rearranged, so one that couldn't be saved counts as not read.
    @MainActor
    func testALogThatCouldNotBeSavedLeavesTheIntervalAlone() async throws {
        var wrote = false
        let log = self.log
        let result = try await AranetSetup.changeInterval(
            from: 300,
            downloadLog: { log },
            keepLog: { _ in throw Failure.disk },
            writeInterval: { wrote = true; return 60 }
        )
        XCTAssertFalse(wrote)
        XCTAssertEqual(result.intervalSeconds, 300)
        XCTAssertEqual(result.readingsDownloaded, 2)
        XCTAssertNotNil(result.refusal)
    }

    func testAHalfDownloadedLogIsNotWhole() {
        var history = AranetHistory(totalReadings: 2, intervalSeconds: 300, ageSeconds: 0)
        for parameter in AranetHistoryParameter.allCases {
            XCTAssertFalse(history.isWhole)
            history.add(AranetHistoryChunk(parameter: parameter, intervalSeconds: nil, totalReadings: nil, ageSeconds: nil, start: 1, values: [1, 2]))
        }
        XCTAssertTrue(history.isWhole)
        XCTAssertTrue(AranetHistory(totalReadings: 0, intervalSeconds: 300, ageSeconds: 0).isWhole)
    }

    // MARK: Which sessions

    private func session(sensor: String = "Aranet4 12345", stopped: Bool = true, logRead: Bool = false) -> CO2Session {
        var session = CO2Session(roomID: UUID(), sensorID: sensor, purpose: .spotReading, startedAt: CO2ReadingsTests.t0, placement: .notPlaced(heightMeters: nil), notes: "")
        if stopped { session.stoppedAt = CO2ReadingsTests.t0.addingTimeInterval(120) }
        if logRead { session.logReadAt = CO2ReadingsTests.t0.addingTimeInterval(180) }
        return session
    }

    func testOnlyFinishedSessionsOfThatSensorWithoutTheirLogWait() {
        let waiting = session()
        let sessions = [waiting, session(logRead: true), session(stopped: false), session(sensor: "Aranet4 99999")]
        XCTAssertEqual(AranetSetup.sessionsWaitingForLog(sessions, sensorID: "Aranet4 12345"), [waiting])
    }

    func testASessionTakesOnlyItsOwnMinutesFromTheLogAndTagsThem() {
        let waiting = session()
        let log = [-1, 0, 1, 2, 3].map { minute in
            CO2Reading(time: CO2ReadingsTests.t0.addingTimeInterval(Double(minute) * 60), co2PPM: 600, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: "Aranet4 12345", source: .history)
        }
        let kept = waiting.readings(fromLog: log)
        XCTAssertEqual(kept.map(\.time), [0.0, 60].map { CO2ReadingsTests.t0.addingTimeInterval($0) })
        XCTAssertTrue(kept.allSatisfy { $0.session == .session(waiting.id) })
    }

    // MARK: The file

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sensor-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheNameCarriesTheSensorAndTheTime() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(CO2SensorLogFile.fileName(sensorID: "Aranet4 12345", at: time), "co2-sensor-log-before-setup-Aranet4-12345-20270115T080000Z.csv")
        XCTAssertTrue(CO2SensorLogFile.isLogFile("co2-sensor-log-before-setup-Aranet4-12345-20270115T080000Z.csv"))
        XCTAssertFalse(CO2SensorLogFile.isLogFile(CO2ReadingsFile.fileName))
    }

    /// A sensor's name comes over the air, so it can't choose where the file lands.
    func testASensorNameCannotLeaveTheFolder() {
        let name = CO2SensorLogFile.fileName(sensorID: "../../a/b.c d", at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertFalse(name.contains("/"))
        XCTAssertFalse(name.contains(".."))
        XCTAssertTrue(name.hasPrefix(CO2SensorLogFile.prefix))
    }

    func testTheWholeDownloadIsSavedInTheReadingsFormatAndStaysOutOfTheRoomsReadings() throws {
        let directory = try folder()
        let url = try CO2SensorLogFile.save(log, sensorID: "Aranet4 12345", at: CO2ReadingsTests.t0, to: directory)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertEqual(text, CO2ReadingsFile.csv(log))
        XCTAssertTrue(text.hasPrefix(CO2ReadingsFile.header))
        XCTAssertEqual(try CO2ReadingsFile.load(from: directory), [], "never in co2-readings.csv")
        XCTAssertEqual(CO2SensorLogFile.names(in: directory), [url.lastPathComponent])
    }

    // MARK: To the lab

    func testTheFileGoesToTheLabAsItsOwnKindInTheSensorFolder() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("sensor-log"))
        try Data(CO2ReadingsFile.csv([CO2ReadingsTests.reading(0)]).utf8).write(to: room.appendingPathComponent(CO2ReadingsFile.fileName))
        let saved = try CO2SensorLogFile.save(log, sensorID: "Aranet4 12345", at: CO2ReadingsTests.t0, to: room)
        let files = SyncTestFixtures.roomFiles(in: room)
        XCTAssertEqual(files.filter { $0.kind == .sensor }.map(\.relativePath), [CO2ReadingsFile.fileName])
        let sent = try XCTUnwrap(files.first { $0.kind == .sensorLog })
        XCTAssertEqual(sent.relativePath, saved.lastPathComponent)
        XCTAssertTrue(sent.labKeyPath.contains("/sensor/co2-sensor-log-before-setup-"), sent.labKeyPath)
        XCTAssertNil(sent.picture)
        XCTAssertNil(SyncFileKind.sensorLog.pictureKind)
    }

    /// The CO2Readings rows follow the kind `.sensor`, so this file alone must not start them.
    func testARoomWithOnlyThisFileHasNoReadingsFile() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("sensor-log-only"))
        _ = try CO2SensorLogFile.save(log, sensorID: "Aranet4 12345", at: CO2ReadingsTests.t0, to: room)
        let files = SyncTestFixtures.roomFiles(in: room)
        XCTAssertFalse(files.contains { $0.kind == .sensor })
        XCTAssertTrue(files.contains { $0.kind == .sensorLog })
    }
}
