import XCTest
@testable import IndoorAirMapperCore

/// The check of a finished export compares manifest.json with the archive it is in. A reader
/// who takes counts and sizes from the manifest must get what the files really hold.
final class ExportValidatorManifestTests: ExportServiceTestCase {
    private let rootFolder = "IndoorAirMapper-DemoClassroom"
    private let roomFolder = "rooms/classroom-101"

    /// An export of the demo classroom, with `change` applied to one of its files.
    private func report(changing path: String? = nil, adding added: [String: Data] = [:], _ change: (inout [String: Any]) -> Void = { _ in }) async throws -> ExportValidationReport {
        let store = makeStore()
        let bundle = try await DemoClassroom.install(into: store, now: PersistenceFixtures.start)
        let result = try await makeService(store).exportProject(id: bundle.project.id)
        let expectation = ExportExpectation(rootFolderName: rootFolder, rooms: [
            ExportExpectedRoom(folderName: "classroom-101", samplerCount: bundle.annotations.samplers.count, hvacCount: bundle.annotations.hvac.count, photoPaths: [], requiresUSDZ: false),
        ])

        let reader = try ZipArchiveReader(url: result.archiveURL)
        let folder = root.appendingPathComponent("changed-\(UUID().uuidString)", isDirectory: true)
        for entry in reader.entries {
            let relative = String(entry.path.dropFirst(rootFolder.count + 1))
            var data = try reader.data(forEntryPath: entry.path)
            if relative == path {
                var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                change(&json)
                data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
            }
            try write(data, to: folder.appendingPathComponent(relative))
        }
        for (relative, data) in added {
            try write(data, to: folder.appendingPathComponent(relative))
        }
        let archive = root.appendingPathComponent("changed-\(UUID().uuidString).zip")
        try ZipArchiveWriter.createArchive(at: archive, fromDirectory: folder, rootFolderName: rootFolder)
        return ExportValidator.validate(archiveURL: archive, expectation: expectation)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func changeRoom(_ manifest: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
        guard var rooms = manifest["rooms"] as? [[String: Any]], !rooms.isEmpty else { return XCTFail("no rooms in the manifest") }
        change(&rooms[0])
        manifest["rooms"] = rooms
    }

    private func assertFails(_ report: ExportValidationReport, mentioning words: String..., file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(report.passed, file: file, line: line)
        let found = report.failureDetails.contains { detail in words.allSatisfy(detail.contains) }
        XCTAssertTrue(found, "\(report.failureDetails)", file: file, line: line)
    }

    func testExportAsItWasWrittenPasses() async throws {
        let report = try await report()
        XCTAssertTrue(report.passed, "\(report.failureDetails)")
    }

    func testRewritingAFileWithoutChangingItStillPasses() async throws {
        // Shows that the helper itself breaks nothing, so the failures below come from the change.
        let report = try await report(changing: "project.json")
        XCTAssertEqual(report.failureDetails, [])
    }

    func testManifestWithAnotherSamplerCountFails() async throws {
        let report = try await report(changing: "manifest.json") { manifest in
            changeRoom(&manifest) { $0["samplerCount"] = 99 }
        }
        assertFails(report, mentioning: "manifest.json", "99 samplers", "classroom-101")
    }

    func testManifestWithAnotherVentOrPhotoCountFails() async throws {
        let vents = try await report(changing: "manifest.json") { manifest in
            changeRoom(&manifest) { $0["hvacCount"] = 0 }
        }
        assertFails(vents, mentioning: "manifest.json", "0 HVAC features")
        let photos = try await report(changing: "manifest.json") { manifest in
            changeRoom(&manifest) { $0["photoCount"] = 7 }
        }
        assertFails(photos, mentioning: "manifest.json", "7 photos")
    }

    func testManifestWithAnotherSizeOfAFileFails() async throws {
        let report = try await report(changing: "manifest.json") { manifest in
            changeRoom(&manifest) { room in
                guard var files = room["files"] as? [[String: Any]], let index = files.firstIndex(where: { $0["path"] as? String == "room.json" }) else { return XCTFail("room.json is not listed") }
                files[index]["bytes"] = 5
                room["files"] = files
            }
        }
        assertFails(report, mentioning: "\(roomFolder)/room.json", "5 bytes")
    }

    func testManifestThatListsAFileTheArchiveDoesNotHaveFails() async throws {
        let report = try await report(changing: "manifest.json") { manifest in
            changeRoom(&manifest) { room in
                var files = room["files"] as? [[String: Any]] ?? []
                files.append(["path": "photos/009.heic", "bytes": 10])
                room["files"] = files
            }
        }
        assertFails(report, mentioning: "\(roomFolder)/photos/009.heic", "missing")
    }

    func testFileInARoomFolderThatTheManifestDoesNotListFails() async throws {
        let report = try await report(adding: ["\(roomFolder)/extra.json": Data("{}".utf8)])
        assertFails(report, mentioning: "\(roomFolder)/extra.json", "not listed")
    }

    func testFileWithAnotherSchemaVersionFails() async throws {
        for path in ["manifest.json", "project.json", "\(roomFolder)/room.json", "\(roomFolder)/annotations.json", "\(roomFolder)/opening-states.json", "\(roomFolder)/room-geometry.json"] {
            let report = try await report(changing: path) { $0["schemaVersion"] = 2 }
            assertFails(report, mentioning: path, "schema version 2")
        }
        // Task 50: airflow.json may be version 1 or 2. Task 68: or 3. Task 74: or 4, nothing else.
        let airflow = "\(roomFolder)/airflow.json"
        assertFails(try await report(changing: airflow) { $0["schemaVersion"] = 5 }, mentioning: airflow, "schema version 5")
    }
}
