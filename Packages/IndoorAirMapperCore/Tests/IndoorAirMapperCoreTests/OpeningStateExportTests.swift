import XCTest
@testable import IndoorAirMapperCore

final class OpeningStateExportTests: XCTestCase {
    private let start = OpeningTestRooms.start

    private func sampleLog(roomID: UUID) throws -> OpeningStateLog {
        let opened = OpeningStateLogEntry.change(
            target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 2", surfaceKind: .door, from: "closed", to: "open",
            occurredAt: start, recordedAt: start.addingTimeInterval(600), source: .user, note: "Propped open, \"for air\"\nby staff"
        )
        let hvac = OpeningStateLogEntry.change(target: .hvacRunning, targetName: "Heating or air conditioning", surfaceKind: nil,
                                               from: "unknown", to: "on", occurredAt: start.addingTimeInterval(60), recordedAt: start.addingTimeInterval(60), source: .user)
        let correction = try OpeningStateLogEntry.correction(of: opened, to: "partiallyOpen", recordedAt: start.addingTimeInterval(900), note: nil)
        return try OpeningStateLog(roomID: roomID).appending(opened).appending(hvac).appending(correction)
    }

    func testTheCSVHasOneRowPerEntryInLogOrder() throws {
        let log = try sampleLog(roomID: UUID())
        let csv = OpeningStateExport.csv(roomID: "room-101", log: log)
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines.first, OpeningStateExport.csvHeader)
        XCTAssertEqual(lines.last, "", "every row ends with CRLF")
        // The note with a comma, quotes, and a line break stays one quoted field.
        XCTAssertTrue(csv.contains("\"Propped open, \"\"for air\"\"\nby staff\""))
        let first = lines[1]
        XCTAssertTrue(first.hasPrefix("room-101,\(log.entries[0].id.uuidString),change,surface,\(OpeningTestRooms.southDoorID.uuidString),Door 2,door,closed,open,2026-09-21T14:13:20Z,2026-09-21T14:23:20Z,user,,"))
        XCTAssertTrue(csv.contains(",change,hvacRunning,,Heating or air conditioning,,unknown,on,2026-09-21T14:14:20Z,2026-09-21T14:14:20Z,user,,\r\n"))
        XCTAssertTrue(csv.contains(",correction,surface,\(OpeningTestRooms.southDoorID.uuidString),Door 2,door,open,partiallyOpen,2026-09-21T14:13:20Z,2026-09-21T14:28:20Z,user,\(log.entries[0].id.uuidString),\r\n"))
    }

    func testAnEmptyLogIsHeaderOnly() {
        XCTAssertEqual(OpeningStateExport.csv(roomID: "r", log: OpeningStateLog(roomID: UUID())), OpeningStateExport.csvHeader + "\r\n")
    }

    func testTheJSONHasTheEntriesAndTheCurrentStates() throws {
        let room = OpeningTestRooms.room(doors: .closed)
        let geometry = try OpeningTestRooms.classroom()
        let document = OpeningStateExport.document(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id), log: try sampleLog(roomID: room.id))
        XCTAssertEqual(document.schemaVersion, 1)
        XCTAssertEqual(document.entries.count, 3)
        let south = try XCTUnwrap(document.currentStates.first { $0.surfaceID == OpeningTestRooms.southDoorID })
        XCTAssertEqual(south.state, .partiallyOpen)
        XCTAssertEqual(south.basis, .own)
        let north = try XCTUnwrap(document.currentStates.first { $0.surfaceID == OpeningTestRooms.northDoorID })
        XCTAssertEqual(north.state, .closed)
        XCTAssertEqual(north.basis, .roomWide)
    }

    func testTheExportContainsBothFilesAndTheReadmeExplainsThem() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store, now: start)
        let log = try OpeningStateLog(roomID: bundle.room.id).appending(.change(
            target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 1", surfaceKind: .door, from: "closed", to: "open",
            occurredAt: start, recordedAt: start, source: .user
        ))
        try await store.saveOpeningStateLog(log, projectID: bundle.project.id)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("opening-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let packager = ProjectPackager(store: store, appVersion: "1", exportedAt: start)
        _ = try await packager.stage(projectID: bundle.project.id, into: directory)
        let rooms = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("rooms"), includingPropertiesForKeys: nil)
        let roomFolder = try XCTUnwrap(rooms.first)
        let csv = try String(contentsOf: roomFolder.appendingPathComponent("opening-states.csv"), encoding: .utf8)
        XCTAssertEqual(csv.components(separatedBy: "\r\n").count, 3, "header, one row, and the last line ending")
        let json = try Data(contentsOf: roomFolder.appendingPathComponent("opening-states.json"))
        let document = try JSONCoding.decoder().decode(ExportOpeningStatesDocument.self, from: json)
        XCTAssertEqual(document.currentStates.first?.state, .open)

        let readme = try String(contentsOf: directory.appendingPathComponent("README.txt"), encoding: .utf8)
        XCTAssertTrue(readme.contains("DOOR AND WINDOW STATES"))
        XCTAssertTrue(readme.contains("opening-states.csv"))
        XCTAssertTrue(readme.contains("\n\nAIRFLOW\n"), "the section keeps the blank line before the next one")
        XCTAssertFalse(readme.contains("\u{2014}"))
    }
}
