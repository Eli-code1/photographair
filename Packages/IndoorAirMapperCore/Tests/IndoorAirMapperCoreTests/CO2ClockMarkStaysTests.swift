import XCTest
@testable import IndoorAirMapperCore

/// Review of task 98, must fix: a reading's steady clock mark (`startClock`: the iPad's boot id and its seconds since it
/// started) stays on the iPad. The privacy manifest lets only differences of the boot time leave it, and the two values
/// together could recognise the iPad. The sessions file sent to the lab and the one in the export leave it out;
/// `clockMovedSeconds`, a difference, still goes.
final class CO2ClockMarkStaysTests: ExportServiceTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func markedSession(roomID: UUID) -> CO2Session {
        var session = CO2Session(roomID: roomID, sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: 1), notes: "")
        session.startClock = CO2ClockMark(boot: "7A1C0F2E-BOOT", seconds: 123_456)
        session.clockMovedSeconds = -3_600
        return session
    }

    func testTheSentSessionsFileHasNoClockMark() throws {
        let room = try SyncTestFixtures.temporaryDirectory("clock-mark")
        try CO2SessionsFile.save([markedSession(roomID: SyncTestFixtures.roomID)], to: room)
        XCTAssertTrue(try String(contentsOf: room.appendingPathComponent(CO2SessionsFile.fileName), encoding: .utf8).contains("startClock"),
                      "the iPad keeps the mark")
        let file = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == CO2SessionsFile.fileName })
        let data = try XCTUnwrap(file.uploadData, "the sessions file goes with bytes of its own")
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("startClock"), text)
        XCTAssertFalse(text.contains("7A1C0F2E-BOOT"), text)
        XCTAssertFalse(text.contains("123456"), text)
        XCTAssertTrue(text.contains("clockMovedSeconds"), "the difference still goes")
        XCTAssertEqual(file.sha256, SyncManifest.sha256(of: data))
        XCTAssertTrue(file.labKeyPath.hasSuffix(SyncManifest.labFileName(for: CO2SessionsFile.fileName, sha256: file.sha256)), "named by what is sent")
    }

    /// A sessions file without a mark (every file written before task 98, and every one the lab already holds) goes with
    /// its own bytes, so it keeps its name at the lab and is not sent again (found by build 96's room folder).
    func testASessionsFileWithoutAMarkGoesAsItIs() throws {
        let room = try SyncTestFixtures.temporaryDirectory("no-clock-mark")
        var session = markedSession(roomID: SyncTestFixtures.roomID)
        session.startClock = nil
        try CO2SessionsFile.save([session], to: room)
        let onDisk = try Data(contentsOf: room.appendingPathComponent(CO2SessionsFile.fileName))
        let file = try XCTUnwrap(SyncTestFixtures.roomFiles(in: room).first { $0.relativePath == CO2SessionsFile.fileName })
        XCTAssertNil(file.uploadData, "nothing to leave out, so the file goes as it is")
        XCTAssertEqual(file.sha256, SyncManifest.sha256(of: onDisk))
    }

    func testTheExportedSessionsFileHasNoClockMark() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let found = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(found)
        try CO2SessionsFile.save([markedSession(roomID: room.id)], to: directory)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, result.report.failureDetails.joined(separator: "\n"))
        let text = try text(result, "rooms/room-214/co2-sessions.json")
        XCTAssertFalse(text.contains("startClock"), text)
        XCTAssertFalse(text.contains("7A1C0F2E-BOOT"), text)
        XCTAssertTrue(text.contains("clockMovedSeconds"), "the difference still goes")
        let sessions = try JSONCoding.decoder().decode(CO2SessionsDocument.self, from: Data(text.utf8)).sessions
        XCTAssertEqual(sessions.first?.clockMovedSeconds, -3_600)
        XCTAssertNil(sessions.first?.startClock)
    }
}
