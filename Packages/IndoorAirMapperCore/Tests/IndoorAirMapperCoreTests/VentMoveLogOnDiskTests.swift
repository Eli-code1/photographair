import XCTest
import simd
@testable import IndoorAirMapperCore

/// vent-moves.json on the disk store (the iPad's store): every other vent move test uses the in-memory store. The log
/// survives a new store, keeps a move found on open once, refuses a file that is not this room's or is from a newer
/// app, and a log that exists but can't be read fails the room's export instead of silently leaving the record out.
final class VentMoveLogOnDiskTests: ProjectStoreTestCase {
    private func move() throws -> VentIntoRoomMove {
        let outside = try AirflowTestRooms.vent(.supply, at: SIMD3(-6, 1.2, 1), surfaceNormal: SIMD3(1, 0, 0))
        return try XCTUnwrap(VentIntoRoom.move(outside, geometry: try AirflowTestRooms.standardRoom()))
    }

    private var date: Date { Date(timeIntervalSince1970: 1_790_000_000) }

    private func logFile(_ project: Project, _ room: RoomRecord) -> URL {
        roomFolder(project.id, room.id).appendingPathComponent(VentMoveLog.fileName)
    }

    func testTheLogIsReadBackByANewStoreAndAMoveFoundOnOpenIsKeptOnce() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let move = try move()
        try await store.appendVentMoves([VentMoveRecord(move: move, source: .cameraPlacement, at: date, appBuild: "89")], projectID: project.id, roomID: room.id)
        try await store.appendVentMoves([VentMoveRecord(move: move, source: .roomOpened, at: date, appBuild: "89")], projectID: project.id, roomID: room.id)
        try await store.appendVentMoves([VentMoveRecord(move: move, source: .roomOpened, at: date.addingTimeInterval(5), appBuild: "89")], projectID: project.id, roomID: room.id)
        try await store.appendVentMoves([], projectID: project.id, roomID: room.id)

        let reopened = try await makeStore().loadVentMoveLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(reopened.roomID, room.id)
        XCTAssertEqual(reopened.records.map(\.source), [.cameraPlacement, .roomOpened], "oldest first, the move on open once")
        XCTAssertEqual(reopened.records.first?.hvacID, move.vent.id)
    }

    func testARoomWithoutALogReadsAsAnEmptyOne() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let log = try await store.loadVentMoveLog(projectID: project.id, roomID: room.id)
        XCTAssertEqual(log, VentMoveLog(roomID: room.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: logFile(project, room).path), "reading writes nothing")
    }

    func testAnotherRoomsLogOrANewerAppsLogIsRefusedAndNotOverwritten() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let record = VentMoveRecord(move: try move(), source: .cameraPlacement, at: date, appBuild: "89")

        let otherRooms = try JSONCoding.encoder().encode(VentMoveLog(roomID: UUID()))
        try otherRooms.write(to: logFile(project, room))
        await expectError(.corruptFile(file: VentMoveLog.fileName)) { _ = try await store.loadVentMoveLog(projectID: project.id, roomID: room.id) }
        await expectError(.corruptFile(file: VentMoveLog.fileName)) { try await store.appendVentMoves([record], projectID: project.id, roomID: room.id) }
        XCTAssertEqual(try Data(contentsOf: logFile(project, room)), otherRooms)

        let newer = try JSONCoding.encoder().encode(VentMoveLog(schemaVersion: VentMoveLog.currentSchemaVersion + 1, roomID: room.id))
        try newer.write(to: logFile(project, room))
        await expectError(.unsupportedSchemaVersion(found: VentMoveLog.currentSchemaVersion + 1, file: VentMoveLog.fileName)) {
            try await store.appendVentMoves([record], projectID: project.id, roomID: room.id)
        }
        XCTAssertEqual(try Data(contentsOf: logFile(project, room)), newer)
    }

    func testALogThatCanNotBeReadFailsTheRoomsExport() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        try Data("{\"schemaVersion\": 1, \"records\": [".utf8).write(to: logFile(project, room))
        do {
            _ = try await VentMoveExport.file(store: store, room: room, projectID: project.id)
            XCTFail("a cut-off log is not readable")
        } catch {
            XCTAssertEqual(error as? ExportError, .roomFileUnreadable(roomName: room.name, file: VentMoveLog.fileName))
        }
    }
}
