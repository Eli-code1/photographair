import XCTest
@testable import IndoorAirMapperCore

/// Task 81: the rows for each LabKey list, with the server's exact column names.
final class SyncRowsTests: XCTestCase {
    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func value(_ row: SyncRow, _ key: String) -> Any? {
        switch row[key] {
        case .text(let text): return text
        case .number(let number): return number
        case .integer(let integer): return integer
        case .bool(let bool): return bool
        case nil: return nil
        }
    }

    func testThePictureRowOfAScanPicture() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("picture-row"))
        let picture = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.kind == .scanPicture })
        let batch = UUID()
        let row = try XCTUnwrap(SyncRows.pictureRow(picture, deviceID: "DEVICE-1", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: batch))
        XCTAssertEqual(value(row, "sha256") as? String, picture.sha256)
        XCTAssertEqual(value(row, "roomID") as? String, SyncTestFixtures.roomID.uuidString)
        XCTAssertEqual(value(row, "projectID") as? String, SyncTestFixtures.projectID.uuidString)
        XCTAssertEqual(value(row, "deviceID") as? String, "DEVICE-1")
        XCTAssertEqual(value(row, "batchID") as? String, batch.uuidString)
        XCTAssertEqual(value(row, "kind") as? String, "scan")
        XCTAssertEqual(value(row, "filePath") as? String, picture.labKeyPath)
        XCTAssertEqual(value(row, "bytes") as? Int, 5)
        XCTAssertEqual(value(row, "takenAt") as? String, "2026-10-14T01:00:00Z")
        let pose = try XCTUnwrap(value(row, "pose") as? String)
        XCTAssertEqual(pose.split(separator: ",").count, 16, "16 numbers as text")
        XCTAssertTrue(pose.hasPrefix("1,0,0,0,"))
        XCTAssertNil(row["answer"])
        XCTAssertEqual(Set(row.keys), ["sha256", "roomID", "projectID", "deviceID", "batchID", "kind", "filePath", "bytes", "pose", "takenAt"])
    }

    func testTheAnsweredPictureRowCarriesTheAnswerAndNoRowForASidecarOrTheMap() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("answer-row"))
        let files = SyncTestFixtures.roomFiles(in: room)
        let answered = try XCTUnwrap(files.first { $0.kind == .answeredPicture })
        let row = try XCTUnwrap(SyncRows.pictureRow(answered, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: UUID()))
        XCTAssertEqual(value(row, "kind") as? String, "answered")
        XCTAssertEqual(value(row, "answer") as? String, "confirmed supply")
        XCTAssertNil(row["pose"])
        for kind in [SyncFileKind.scanPictureSidecar, .answeredPictureSidecar, .roomFile, .worldMap, .model] {
            let file = try XCTUnwrap(files.first { $0.kind == kind })
            XCTAssertNil(SyncRows.pictureRow(file, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: UUID()), kind.rawValue)
        }
        let photo = try XCTUnwrap(files.first { $0.kind == .photo })
        XCTAssertEqual(value(try XCTUnwrap(SyncRows.pictureRow(photo, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: UUID())), "kind") as? String, "photo")
    }

    func testTheRowOfAPictureWaitingInTheRecordIsTheSameRow() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("entry-row"))
        let picture = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.kind == .answeredPicture })
        var record = SendRecord()
        record.record(picture, answer: .created, at: SyncTestFixtures.day)
        let batch = UUID()
        let fromEntry = SyncRows.pictureRow(try XCTUnwrap(record.picturesWithoutRows.first), deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: batch)
        let fromFile = SyncRows.pictureRow(picture, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: batch)
        XCTAssertEqual(fromEntry, fromFile)
    }

    func testTheRoomVersionRow() {
        let row = SyncRows.roomVersionRow(room: SyncTestFixtures.room(), samplerCount: 1, ventCount: 2, deviceID: "D", sentAt: SyncTestFixtures.laterDay)
        XCTAssertEqual(value(row, "roomID") as? String, SyncTestFixtures.roomID.uuidString)
        XCTAssertEqual(value(row, "projectID") as? String, SyncTestFixtures.projectID.uuidString)
        XCTAssertEqual(value(row, "name") as? String, "Room 214")
        XCTAssertEqual(value(row, "scanStatus") as? String, "complete")
        XCTAssertEqual(value(row, "scannedAt") as? String, "2026-10-14T01:00:00Z")
        XCTAssertEqual(value(row, "samplerCount") as? Int, 1)
        XCTAssertEqual(value(row, "ventCount") as? Int, 2)
        let folder = "devices/D/projects/\(SyncTestFixtures.projectID.uuidString)/rooms/\(SyncTestFixtures.roomID.uuidString)"
        XCTAssertEqual(value(row, "folder") as? String, folder)
        XCTAssertEqual(value(row, "roomFolder") as? String, folder, "the same, should the lab take a column named folder for its own")
        XCTAssertEqual(value(row, "sentAt") as? String, "2026-10-14T01:00:00Z")
        var unscanned = SyncTestFixtures.room()
        unscanned.scanStatus = .notScanned
        unscanned.scanCompletedAt = nil
        XCTAssertNil(SyncRows.roomVersionRow(room: unscanned, samplerCount: 0, ventCount: 0, deviceID: "D", sentAt: SyncTestFixtures.day)["scannedAt"])
    }

    /// Task b109: the room's location goes with its row; a room without one sends no location columns.
    func testTheRoomVersionRowCarriesTheRoomsLocation() {
        XCTAssertNil(SyncRows.roomVersionRow(room: SyncTestFixtures.room(), samplerCount: 0, ventCount: 0, deviceID: "D", sentAt: SyncTestFixtures.day)["latitude"])
        var room = SyncTestFixtures.room()
        room.location = RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: SyncTestFixtures.day)
        let row = SyncRows.roomVersionRow(room: room, samplerCount: 0, ventCount: 0, deviceID: "D", sentAt: SyncTestFixtures.laterDay)
        XCTAssertEqual(value(row, "latitude") as? Double, 43.0731)
        XCTAssertEqual(value(row, "longitude") as? Double, -89.4012)
        XCTAssertEqual(value(row, "locationAccuracyMeters") as? Double, 12)
        XCTAssertEqual(value(row, "locationApproximate") as? Bool, false)
        XCTAssertEqual(value(row, "locationTakenAt") as? String, "2026-10-14T00:00:00Z")
    }

    /// Task 88: the folder came out empty in the lab. It is in the body the client sends, under both names.
    func testTheRoomFolderIsInTheBodyThatIsSent() throws {
        let row = SyncRows.roomVersionRow(room: SyncTestFixtures.room(), samplerCount: 0, ventCount: 0, deviceID: "D", sentAt: SyncTestFixtures.day)
        let body = try SyncRows.insertBody(list: .roomVersions, rows: [row])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let sent = try XCTUnwrap((object["rows"] as? [[String: Any]])?.first)
        let folder = "devices/D/projects/\(SyncTestFixtures.projectID.uuidString)/rooms/\(SyncTestFixtures.roomID.uuidString)"
        XCTAssertEqual(sent["folder"] as? String, folder)
        XCTAssertEqual(sent["roomFolder"] as? String, folder)
    }

    func testTheVentAndSamplerRows() throws {
        let annotations = try SyncTestFixtures.annotations()
        let vents = SyncRows.ventRows(annotations, sentAt: SyncTestFixtures.day)
        XCTAssertEqual(vents.count, 1)
        let vent = vents[0]
        XCTAssertEqual(value(vent, "ventID") as? String, SyncTestFixtures.ventID.uuidString)
        XCTAssertEqual(value(vent, "roomID") as? String, SyncTestFixtures.roomID.uuidString)
        XCTAssertEqual(value(vent, "type") as? String, "supply")
        XCTAssertEqual(value(vent, "x") as? Double, 1)
        XCTAssertEqual(value(vent, "y") as? Double, 2.5)
        XCTAssertEqual(value(vent, "z") as? Double, -3)
        XCTAssertEqual(value(vent, "widthMeters") as? Double, 0.6)
        XCTAssertEqual(value(vent, "heightMeters") as? Double, 0.3)
        XCTAssertEqual(value(vent, "source") as? String, "visionAutomatic")
        XCTAssertEqual(value(vent, "markedDuringScan") as? Bool, true)
        XCTAssertEqual(value(vent, "sentAt") as? String, "2026-10-14T00:00:00Z")
        // Task b111, fix round 1: the tilt the scan measured, a whole number, left out when there is none.
        XCTAssertEqual(vent["plateTiltDegrees"], .integer(30))
        var flat = annotations
        flat.hvac[0].plateTiltDegrees = nil
        XCTAssertNil(SyncRows.ventRows(flat, sentAt: SyncTestFixtures.day)[0]["plateTiltDegrees"])
        let samplers = SyncRows.samplerRows(annotations, sentAt: SyncTestFixtures.day)
        XCTAssertEqual(samplers.count, 1)
        let sampler = samplers[0]
        XCTAssertEqual(value(sampler, "samplerID") as? String, SyncTestFixtures.samplerID.uuidString)
        XCTAssertEqual(value(sampler, "label") as? String, "S1")
        XCTAssertEqual(value(sampler, "type") as? String, "AerosolSense")
        XCTAssertEqual(value(sampler, "x") as? Double, 0.5)
        XCTAssertEqual(value(sampler, "z") as? Double, 0.25)
        XCTAssertEqual(Set(sampler.keys), ["samplerID", "roomID", "label", "type", "x", "y", "z", "sentAt"])
    }

    func testTheProjectUploadsAndDevicesRows() {
        let project = SyncRows.projectVersionRow(SyncTestFixtures.project(), sentAt: SyncTestFixtures.day)
        XCTAssertEqual(value(project, "projectID") as? String, SyncTestFixtures.projectID.uuidString)
        XCTAssertEqual(value(project, "name") as? String, "Engineering")
        XCTAssertEqual(value(project, "site") as? String, "Madison")
        XCTAssertEqual(value(project, "investigator") as? String, "A. Researcher")
        XCTAssertEqual(value(project, "date") as? String, "2026-10-14T00:00:00Z")
        XCTAssertEqual(value(project, "notes") as? String, "first visit")
        XCTAssertEqual(value(project, "sentAt") as? String, "2026-10-14T00:00:00Z")

        let batch = UUID()
        let upload = SyncRows.uploadRow(batchID: batch, deviceID: "D", startedAt: SyncTestFixtures.day, finishedAt: SyncTestFixtures.laterDay, files: 12, bytes: 34_000_000, outcome: "sent")
        XCTAssertEqual(value(upload, "batchID") as? String, batch.uuidString)
        XCTAssertEqual(value(upload, "files") as? Int, 12)
        XCTAssertEqual(value(upload, "bytes") as? Int, 34_000_000)
        XCTAssertEqual(value(upload, "outcome") as? String, "sent")
        XCTAssertEqual(Set(upload.keys), ["batchID", "deviceID", "startedAt", "finishedAt", "files", "bytes", "outcome"])

        let device = SyncRows.deviceRow(deviceID: "D", name: "Lab iPad", model: "iPad16,3", appBuild: "68", enrolledOn: SyncTestFixtures.day)
        XCTAssertEqual(Set(device.keys), ["deviceID", "name", "model", "appBuild", "enrolledOn"])
        XCTAssertEqual(value(device, "appBuild") as? String, "68")
    }

    /// Task 82: one CO2Readings row per reading; a value the sensor had none for is left out.
    /// Task 89: only readings of a session are rows, and each row carries the session's id.
    func testTheCO2ReadingRows() throws {
        let roomID = SyncTestFixtures.roomID
        let sessionID = UUID()
        var full = CO2ReadingsTests.reading(0)
        full.session = .session(sessionID)
        let bare = CO2Reading(time: CO2ReadingsTests.t0.addingTimeInterval(60), co2PPM: nil, temperatureCelsius: nil, humidityPercent: nil, pressureHPa: nil, sensorID: "Aranet4 12345", source: .history, session: .session(sessionID))
        var outside = CO2ReadingsTests.reading(120)
        outside.session = .none
        var older = CO2ReadingsTests.reading(180)
        older.session = .beforeGuidedSessions
        let rows = SyncRows.co2ReadingRows([full, outside, bare, older], roomID: roomID, sentAt: SyncTestFixtures.laterDay)
        XCTAssertEqual(rows.count, 2, "readings outside a session never count for the room")
        XCTAssertEqual(rows[0]["session"], .text(sessionID.uuidString))
        XCTAssertEqual(rows[1]["session"], .text(sessionID.uuidString))
        XCTAssertEqual(rows[0]["roomID"], .text(roomID.uuidString))
        XCTAssertEqual(rows[0]["sensorID"], .text("Aranet4 12345"))
        XCTAssertEqual(rows[0]["time"], .text("2026-10-14T17:46:40Z"))
        XCTAssertEqual(rows[0]["co2"], .integer(612))
        XCTAssertEqual(rows[0]["temperature"], .number(20.75))
        XCTAssertEqual(rows[0]["humidity"], .number(53))
        XCTAssertEqual(rows[0]["pressure"], .number(1012.3))
        XCTAssertEqual(rows[0]["source"], .text("live"))
        XCTAssertNotNil(rows[0]["sentAt"])
        XCTAssertNil(rows[1]["co2"])
        XCTAssertNil(rows[1]["temperature"])
        XCTAssertEqual(rows[1]["source"], .text("history"))
        XCTAssertEqual(SyncList.co2Readings.rawValue, "CO2Readings")
    }

    func testTheInsertBodyNamesTheListsSchemaAndTheRows() throws {
        let rows = [SyncRows.deviceRow(deviceID: "D", name: "Lab iPad", model: "iPad16,3", appBuild: "68", enrolledOn: SyncTestFixtures.day)]
        let body = try json(try SyncRows.insertBody(list: .devices, rows: rows))
        XCTAssertEqual(body["schemaName"] as? String, "lists")
        XCTAssertEqual(body["queryName"] as? String, "Devices")
        let sent = try XCTUnwrap(body["rows"] as? [[String: Any]])
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0]["deviceID"] as? String, "D")
        XCTAssertEqual(sent[0]["enrolledOn"] as? String, "2026-10-14T00:00:00Z")
        XCTAssertEqual(SyncList.allCases.map(\.rawValue), ["Pictures", "RoomVersions", "VentVersions", "SamplerVersions", "ProjectVersions", "Uploads", "Devices", "CO2Readings", "AppLogs"])
    }

    /// Task 87: one AppLogs row per log file sent.
    func testTheAppLogRow() {
        let row = SyncRows.appLogRow(deviceID: "D", file: "flight-1.log", filePath: "devices/D/logs/flight-1.log", startedAt: SyncTestFixtures.day, bytes: 1234, warnings: 3, appBuild: "71", sentAt: SyncTestFixtures.laterDay)
        XCTAssertEqual(row["deviceID"], .text("D"))
        XCTAssertEqual(row["file"], .text("flight-1.log"))
        XCTAssertEqual(row["filePath"], .text("devices/D/logs/flight-1.log"))
        XCTAssertEqual(row["startedAt"], .text("2026-10-14T00:00:00Z"))
        XCTAssertEqual(row["bytes"], .integer(1234))
        XCTAssertEqual(row["warnings"], .integer(3))
        XCTAssertEqual(row["appBuild"], .text("71"))
        XCTAssertEqual(row["sentAt"], .text("2026-10-14T01:00:00Z"))
        XCTAssertEqual(row.count, 8)
    }
}
