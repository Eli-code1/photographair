import XCTest
@testable import IndoorAirMapperCore

/// Audit GEOM-3: the first scan filled the room's door answer (every door closed). After Scan Again the new scan saw
/// the doors open, but the answer no person gave stayed "closed" and beat the newer observation. An answer that came
/// from a scan now follows the newest scan; an answer a person gave still stays.
final class RescanDoorAnswerTests: XCTestCase {
    private let first = Date(timeIntervalSince1970: 1_800_000_000)

    private func room(doorsOpen: Bool, at date: Date) throws -> RoomGeometry {
        let door = RoomSurface(
            kind: .door, transform: try SpatialTransform(translation: SIMD3(0, 1, -3)),
            dimensions: CodableVector3(x: 0.9, y: 2, z: 0), doorIsOpen: doorsOpen
        )
        return RoomGeometry(source: .roomPlan, surfaces: [door], capturedAt: date)
    }

    /// What the app does when a scan is saved: the room record, then the log of the doors.
    private func saveScan(_ geometry: RoomGeometry, store: InMemoryProjectStore, projectID: UUID, roomID: UUID, at date: Date) async throws {
        let update = try await ScanRules.completeScan(store: store, projectID: projectID, roomID: roomID, geometry: geometry, location: nil, at: date)
        let editor = OpeningStateEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.recordScan(geometry: geometry, names: [:], previous: update.before, updated: update.after, at: date)
    }

    func testASecondScanReplacesTheDoorAnswerTheFirstScanFilledIn() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        try await saveScan(try room(doorsOpen: false, at: first), store: store, projectID: projectID, roomID: roomID, at: first)
        let afterFirst = try await store.loadRoom(projectID: projectID, roomID: roomID)
        XCTAssertEqual(afterFirst.doorState, .closed)

        let later = first.addingTimeInterval(300)
        try await saveScan(try room(doorsOpen: true, at: later), store: store, projectID: projectID, roomID: roomID, at: later)

        let afterSecond = try await store.loadRoom(projectID: projectID, roomID: roomID)
        XCTAssertEqual(afterSecond.doorState, .open)
    }

    func testADoorAnswerAPersonGaveStays() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        try await saveScan(try room(doorsOpen: false, at: first), store: store, projectID: projectID, roomID: roomID, at: first)
        // The person answers "closed" in the room form (logged as theirs).
        var log = try await store.loadOpeningStateLog(projectID: projectID, roomID: roomID)
        log.entries.append(.change(
            target: .allDoors, targetName: OpeningStateLog.allDoorsName, surfaceKind: nil, from: "closed", to: "closed",
            occurredAt: first.addingTimeInterval(60), recordedAt: first.addingTimeInterval(60), source: .user
        ))
        try await store.saveOpeningStateLog(log, projectID: projectID)

        let later = first.addingTimeInterval(300)
        try await saveScan(try room(doorsOpen: true, at: later), store: store, projectID: projectID, roomID: roomID, at: later)

        let afterSecond = try await store.loadRoom(projectID: projectID, roomID: roomID)
        XCTAssertEqual(afterSecond.doorState, .closed, "a person's answer beats a scan")
    }
}
