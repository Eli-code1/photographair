import XCTest
@testable import IndoorAirMapperCore

/// The store without files (previews and tests) has no room.usdz to give. Audit STORE-2: a room scanned with RoomPlan
/// whose model isn't there is exported without it (`hasUSDZ` false), as EXPORT-FORMAT.md says, instead of blocking
/// every export of the project.
final class ExportInMemoryStoreTests: ExportServiceTestCase {
    func testScannedRoomWithoutItsModelIsExportedWithoutIt() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store, now: PersistenceFixtures.start)
        var room = bundle.room
        room.geometrySource = .roomPlan
        try await store.saveRoom(room)

        let result = try await makeService(store).exportProject(id: bundle.project.id)

        XCTAssertTrue(result.report.passed, "\(result.report)")
        let rooms = try XCTUnwrap(try jsonObject(result, "manifest.json")["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.first?["hasUSDZ"] as? Bool, false)
    }
}
