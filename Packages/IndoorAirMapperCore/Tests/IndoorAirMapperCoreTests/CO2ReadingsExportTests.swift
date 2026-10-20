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
        } catch ExportError.failedToExportRoom(let name) {
            XCTAssertEqual(name, room.name)
        }
    }

    func testTheReadmeSectionHasNoLongLineAndNoDash() {
        for line in CO2ReadingsExport.readmeSection.components(separatedBy: "\n") {
            XCTAssertLessThanOrEqual(line.count, 90, line)
            XCTAssertFalse(line.contains("\u{2014}"), line)
        }
    }
}
