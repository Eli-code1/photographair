import XCTest
@testable import IndoorAirMapperCore

/// The store without files (previews and tests) has no room.usdz to give. A room that says it
/// was scanned with RoomPlan must then fail the export check by name, not pass without its model.
final class ExportInMemoryStoreTests: ExportServiceTestCase {
    func testScannedRoomWithoutItsModelFailsTheCheckAndLeavesNoArchive() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store, now: PersistenceFixtures.start)
        var room = bundle.room
        room.geometrySource = .roomPlan
        try await store.saveRoom(room)

        let failures = await expectValidationFailure(makeService(store), projectID: bundle.project.id)

        XCTAssertTrue(failures.contains { $0.contains("room.usdz is missing or empty") }, "\(failures)")
        XCTAssertEqual(try zipFilesInOutput(), [])
    }
}
