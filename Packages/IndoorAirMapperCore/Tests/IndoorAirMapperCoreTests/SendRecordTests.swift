import XCTest
@testable import IndoorAirMapperCore

/// Task 81: the file per room that remembers what was sent. A file in it is never sent again.
final class SendRecordTests: XCTestCase {
    func testNoFileMeansNothingSent() throws {
        let room = try SyncTestFixtures.temporaryDirectory("none")
        let record = SendRecord.load(fromDirectory: room)
        XCTAssertEqual(record.entries, [])
        XCTAssertNil(record.lastSentAt)
    }

    func testARecordedFileIsNotSentAgain() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("again"))
        let files = SyncTestFixtures.roomFiles(in: room)
        var record = SendRecord.load(fromDirectory: room)
        XCTAssertEqual(record.unsent(from: files).count, files.count)
        record.record(files[0], answer: .created, at: SyncTestFixtures.day)
        record.record(files[1], answer: .alreadyThere, at: SyncTestFixtures.day)
        XCTAssertEqual(record.unsent(from: files).map(\.relativePath), Array(files.dropFirst(2)).map(\.relativePath))
        XCTAssertTrue(record.isSent(files[1]), "a refusal for a name that exists is done too")
        XCTAssertEqual(record.lastSentAt, SyncTestFixtures.day)
    }

    func testTheRecordSurvivesARestart() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("restart"))
        let files = SyncTestFixtures.roomFiles(in: room)
        var record = SendRecord.load(fromDirectory: room)
        record.record(files[0], answer: .created, at: SyncTestFixtures.day)
        record.recordRows(of: .roomVersions, sourceHash: "abc")
        try record.save(toDirectory: room)
        let loaded = SendRecord.load(fromDirectory: room)
        XCTAssertEqual(loaded, record)
        XCTAssertEqual(loaded.entries.first?.answer, .created)
        XCTAssertEqual(loaded.entries.first?.labKeyPath, files[0].labKeyPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: room.appendingPathComponent(SendRecord.fileName).path))
    }

    func testAnUnreadableRecordReadsAsEmptySoNothingIsLostOnlySentTwice() throws {
        let room = try SyncTestFixtures.temporaryDirectory("broken")
        try Data("not json".utf8).write(to: room.appendingPathComponent(SendRecord.fileName))
        XCTAssertEqual(SendRecord.load(fromDirectory: room).entries, [])
    }

    func testAChangedFileHasANewNameAndIsSentAgain() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("changed"))
        var record = SendRecord.load(fromDirectory: room)
        let before = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == "room.json" })
        record.record(before, answer: .created, at: SyncTestFixtures.day)
        var room214 = SyncTestFixtures.room()
        room214.name = "Room 215"
        try JSONCoding.encoder().encode(room214).write(to: room.appendingPathComponent("room.json"))
        let after = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == "room.json" })
        XCTAssertNotEqual(before.sha256, after.sha256)
        XCTAssertFalse(record.isSent(after))
        XCTAssertTrue(record.isSent(before), "the old version stays recorded")
    }

    func testPicturesWaitForTheirRowsUntilTheRowsAreRecorded() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("rows"))
        let files = SyncTestFixtures.roomFiles(in: room)
        var record = SendRecord.load(fromDirectory: room)
        for file in files { record.record(file, answer: .created, at: SyncTestFixtures.day) }
        let waiting = record.picturesWithoutRows
        XCTAssertEqual(waiting.map(\.kind), [.answeredPicture, .photo, .scanPicture], "one row per picture, none for sidecars, room files, the map or the model")
        XCTAssertEqual(waiting.first?.picture?.answer, "confirmed supply", "the row's facts travel with the entry")
        record.recordRows(forPaths: Set(waiting.map(\.labKeyPath)), at: SyncTestFixtures.laterDay)
        XCTAssertEqual(record.picturesWithoutRows, [])
        XCTAssertEqual(record.entries.first { $0.kind == .photo }?.rowSentAt, SyncTestFixtures.laterDay)
    }

    /// An iPad hit this on 2026-11-20: a send in the background was cut short (its task cancelled) after every picture
    /// was in the lab and only the first chunk of Pictures rows went in. The record kept on disk says which pictures
    /// still want rows, so the next full run writes those rows (and only those) without sending any file again.
    func testASendCutShortLeavesItsPicturesWaitingForRowsAndTheNextRunWritesThem() throws {
        let room = try SyncTestFixtures.writeRoom(into: SyncTestFixtures.temporaryDirectory("cut-short"))
        let files = SyncTestFixtures.roomFiles(in: room)
        var record = SendRecord.load(fromDirectory: room)
        for file in files { record.record(file, answer: .created, at: SyncTestFixtures.day) }
        let pictures = record.picturesWithoutRows
        XCTAssertEqual(pictures.count, 3)
        record.recordRows(forPaths: [pictures[0].labKeyPath], at: SyncTestFixtures.day)
        try record.save(toDirectory: room)

        let next = SendRecord.load(fromDirectory: room)
        XCTAssertEqual(next.unsent(from: files), [], "no file goes twice")
        XCTAssertEqual(next.picturesWithoutRows.map(\.labKeyPath), pictures.dropFirst().map(\.labKeyPath))
        let planned = SyncPlan.Room(project: SyncTestFixtures.project(), room: SyncTestFixtures.room(), samplerCount: 0, ventCount: 0,
                                    directory: room, manifest: files, record: next)
        XCTAssertEqual(planned.unsent, [])
        XCTAssertEqual(planned.listsWaiting.first, .pictures, "the next run still appends the Pictures rows")
        let batch = UUID()
        for entry in next.picturesWithoutRows {
            let file = try XCTUnwrap(files.first { $0.labKeyPath == entry.labKeyPath })
            XCTAssertEqual(SyncRows.pictureRow(entry, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: batch),
                           SyncRows.pictureRow(file, deviceID: "D", projectID: SyncTestFixtures.projectID, roomID: SyncTestFixtures.roomID, batchID: batch),
                           "the row from the record is the row the cut-short run would have written for \(entry.labKeyPath)")
        }

        var finished = next
        finished.recordRows(forPaths: Set(next.picturesWithoutRows.map(\.labKeyPath)), at: SyncTestFixtures.laterDay)
        XCTAssertEqual(finished.picturesWithoutRows, [])
        XCTAssertEqual(finished.entries.first { $0.labKeyPath == pictures[0].labKeyPath }?.rowSentAt, SyncTestFixtures.day,
                       "the first chunk's rows are not written again")
        let done = SyncPlan.Room(project: SyncTestFixtures.project(), room: SyncTestFixtures.room(), samplerCount: 0, ventCount: 0,
                                 directory: room, manifest: files, record: finished)
        XCTAssertFalse(done.listsWaiting.contains(.pictures))
    }

    /// Task 82: the file is append only, so a count says which readings have their rows in.
    func testCO2RowsAreCountedAndTheRestIsStillToSend() throws {
        var record = SendRecord()
        let readings = (0..<5).map { CO2ReadingsTests.reading(Double($0) * 60) }
        XCTAssertEqual(record.unsentCO2Readings(of: readings).count, 5)
        record.recordCO2Rows(sent: 3)
        XCTAssertEqual(record.unsentCO2Readings(of: readings).map(\.time), Array(readings.dropFirst(3)).map(\.time))
        record.recordCO2Rows(sent: 2)
        XCTAssertEqual(record.unsentCO2Readings(of: readings), [])
        let directory = try SyncTestFixtures.temporaryDirectory("co2-record")
        try record.save(toDirectory: directory)
        XCTAssertEqual(SendRecord.load(fromDirectory: directory).co2ReadingsSent, 5)
        let older = Data("""
        {"schemaVersion":1,"entries":[],"versions":{}}
        """.utf8)
        try older.write(to: directory.appendingPathComponent(SendRecord.fileName))
        XCTAssertEqual(SendRecord.load(fromDirectory: directory).unsentCO2Readings(of: readings).count, 5, "an older record means no rows yet")
    }

    /// A damaged record with a count below zero stopped the app (a negative drop is a trap). It now
    /// means no rows yet, so every reading goes again, which loses nothing.
    func testADamagedNegativeReadingCountStillListsTheReadings() throws {
        let readings = (0..<3).map { CO2ReadingsTests.reading(Double($0) * 60) }
        let directory = try SyncTestFixtures.temporaryDirectory("co2-record-damaged")
        let damaged = Data("""
        {"schemaVersion":1,"entries":[],"versions":{},"co2ReadingsSent":-4}
        """.utf8)
        try damaged.write(to: directory.appendingPathComponent(SendRecord.fileName))
        var record = SendRecord.load(fromDirectory: directory)
        XCTAssertEqual(record.unsentCO2Readings(of: readings).count, 3)
        record.recordCO2Rows(sent: 2)
        XCTAssertEqual(record.unsentCO2Readings(of: readings).count, 1, "the count starts again from none")
    }

    func testVersionRowsAreAppendedOncePerVersionOfTheSourceFile() {
        var record = SendRecord()
        XCTAssertTrue(record.needsRows(of: .roomVersions, sourceHash: "a"))
        record.recordRows(of: .roomVersions, sourceHash: "a")
        XCTAssertFalse(record.needsRows(of: .roomVersions, sourceHash: "a"))
        XCTAssertTrue(record.needsRows(of: .roomVersions, sourceHash: "b"), "the room changed: a new version row")
        XCTAssertTrue(record.needsRows(of: .ventVersions, sourceHash: "a"), "each list on its own")
    }
}
