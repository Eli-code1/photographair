import XCTest
@testable import IndoorAirMapperCore

/// Task 82: co2-readings.csv in the room folder of the export, and the README's section.
final class CO2ReadingsExportTests: ExportServiceTestCase {
    func testTheRoomsFileIsExportedAsItIsAndListedInTheManifest() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let directoryURL = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(directoryURL)
        let readings = [CO2ReadingsTests.reading(0), CO2ReadingsTests.reading(300, source: .history)]
        try CO2ReadingsFile.append(readings, to: directory)
        try ChosenCO2Sensor(sensorID: "Aranet4 12345", peripheralID: nil, chosenAt: CO2ReadingsTests.t0).save(to: directory)

        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertTrue(result.report.passed, result.report.failureDetails.joined(separator: "\n"))
        let csv = try text(result, "rooms/room-214/co2-readings.csv")
        XCTAssertEqual(CO2ReadingsFile.parse(csv), readings)
        let manifest = try jsonObject(result, "manifest.json")
        let rooms = try XCTUnwrap(manifest["rooms"] as? [[String: Any]])
        let files = try XCTUnwrap(rooms.first?["files"] as? [[String: Any]])
        let listed = try XCTUnwrap(files.first { $0["path"] as? String == "co2-readings.csv" })
        XCTAssertEqual(listed["bytes"] as? Int, csv.utf8.count)
        XCTAssertFalse(files.contains { $0["path"] as? String == ChosenCO2Sensor.fileName }, "the iPad's own handle for the sensor stays on the iPad")
        let readme = try text(result, "README.txt")
        XCTAssertTrue(readme.contains("\nCO2 READINGS\n"))
        XCTAssertTrue(readme.contains("co2-readings.csv"))
        XCTAssertTrue(readme.contains("\n\nAIRFLOW\n"), "the section keeps the blank line before the next one")
        XCTAssertFalse(readme.contains("\u{2014}"))
    }

    /// Task 89: co2-sessions.json goes with the room files; a room without one gets an empty list.
    func testTheSessionsFileGoesWithTheRoom() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let directoryURL = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(directoryURL)
        var session = CO2Session(roomID: room.id, sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: CO2ReadingsTests.t0, placement: .notPlaced(heightMeters: 1), notes: "")
        session.stoppedAt = CO2ReadingsTests.t0.addingTimeInterval(1200)
        session.quality = CO2SessionQuality(minutesRun: 20, settling: 5, kept: 15, flagged: 0, stuck: 0, moved: 0, breath: 0, gap: 0)
        try CO2SessionsFile.save([session], to: directory)
        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertTrue(result.report.passed, result.report.failureDetails.joined(separator: "\n"))
        let data = Data(try text(result, "rooms/room-214/co2-sessions.json").utf8)
        XCTAssertEqual(try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: data).sessions, [session])
        let readme = try text(result, "README.txt")
        XCTAssertTrue(readme.contains("co2-sessions.json"))
        XCTAssertTrue(readme.contains("before guided sessions"))

        let bare = makeStore()
        let (bareProject, _) = try await makeSyntheticProject(bare)
        let empty = try await makeService(bare).exportProject(id: bareProject.id)
        let emptyData = Data(try text(empty, "rooms/room-214/co2-sessions.json").utf8)
        XCTAssertEqual(try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: emptyData).sessions, [])
    }

    /// Task 89: a readings file of build 72 goes out with the session column, its rows marked.
    func testAnOlderReadingsFileGoesOutMarked() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let directoryURL = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(directoryURL)
        let old = "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source\r\n2026-10-14T17:46:40Z,612,20.75,53.0,1012.3,Aranet4 12345,history\r\n"
        try Data(old.utf8).write(to: directory.appendingPathComponent(CO2ReadingsFile.fileName))
        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertTrue(result.report.passed, result.report.failureDetails.joined(separator: "\n"))
        XCTAssertEqual(try text(result, "rooms/room-214/co2-readings.csv"), CO2ReadingsFile.header + "\r\n2026-10-14T17:46:40Z,612,20.75,53.0,1012.3,Aranet4 12345,history,before guided sessions\r\n")
    }

    func testARoomWithoutASensorGetsTheHeaderAlone() async throws {
        let store = makeStore()
        let (project, _) = try await makeSyntheticProject(store)
        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertEqual(try text(result, "rooms/room-214/co2-readings.csv"), CO2ReadingsFile.header + "\r\n")
    }

    func testAStoreWithoutFilesGetsTheHeaderAlone() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store, now: CO2ReadingsTests.t0)
        let file = try await CO2ReadingsExport.file(store: store, room: bundle.room, projectID: bundle.project.id)
        XCTAssertEqual(file.name, "co2-readings.csv")
        XCTAssertEqual(String(decoding: file.data, as: UTF8.self), CO2ReadingsFile.header + "\r\n")
    }

    func testAFileThatCannotBeReadFailsTheRoom() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let directoryURL = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(directoryURL)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent(CO2ReadingsFile.fileName), withIntermediateDirectories: true)
        do {
            _ = try await CO2ReadingsExport.file(store: store, room: room, projectID: project.id)
            XCTFail("a folder in the file's place is not readable")
        } catch ExportError.roomFileUnreadable(let name, let file) {
            XCTAssertEqual(name, room.name)
            XCTAssertEqual(file, CO2ReadingsFile.fileName)
        }
    }

    /// The log saved before a sensor's setup goes out as it is, next to the room's readings, which it stays out of.
    func testTheLogSavedBeforeSetupGoesOutUntouched() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let directoryURL = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(directoryURL)
        let log = [CO2ReadingsTests.reading(0), CO2ReadingsTests.reading(60)]
        let saved = try CO2SensorLogFile.save(log, sensorID: "Aranet4 12345", at: CO2ReadingsTests.t0, to: directory)
        let result = try await makeService(store).exportProject(id: project.id)
        XCTAssertEqual(try text(result, "rooms/room-214/\(saved.lastPathComponent)"), CO2ReadingsFile.csv(log))
        XCTAssertEqual(try text(result, "rooms/room-214/co2-readings.csv"), CO2ReadingsFile.header + "\r\n")
        XCTAssertTrue(CO2ReadingsExport.readmeSection.contains(CO2SensorLogFile.prefix))
    }

    func testTheReadmeSectionHasNoLongLineAndNoDash() {
        for line in CO2ReadingsExport.readmeSection.components(separatedBy: "\n") {
            XCTAssertLessThanOrEqual(line.count, 90, line)
            XCTAssertFalse(line.contains("\u{2014}"), line)
        }
    }
}
