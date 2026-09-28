import XCTest
@testable import IndoorAirMapperCore

final class OpeningAnnotationCodingTests: XCTestCase {
    /// annotations.json as saved before doors and windows had their own details.
    private let oldAnnotations = """
    {
      "coordinateUnits" : "meters",
      "hvac" : [],
      "measurements" : [],
      "photos" : [],
      "referencePoints" : [],
      "rejectedHVACCandidates" : [],
      "roomID" : "B3D13A10-0000-4000-8000-000000000002",
      "samplers" : [],
      "schemaVersion" : 1
    }
    """

    func testAnOldRoomLoadsWithNoOpeningDetails() throws {
        let annotations = try SchemaMigration.decode(RoomAnnotations.self, from: Data(oldAnnotations.utf8), file: "annotations.json")
        XCTAssertNil(annotations.openings)
        XCTAssertNil(annotations.openingDetails(for: OpeningTestRooms.southDoorID))
    }

    func testARoomWithoutDetailsIsSavedWithoutTheKey() throws {
        let data = try JSONCoding.encoder().encode(RoomAnnotations(roomID: UUID()))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["openings"])
    }

    func testDetailsRoundTripKeyedByTheSurface() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.setOpeningDetails(OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "Hall door", hingeFlipped: true, swingFlipped: false))
        annotations.setOpeningDetails(OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "Hall door", hingeFlipped: true, swingFlipped: true))
        XCTAssertEqual(annotations.openings?.count, 1, "one entry per surface")
        let decoded = try JSONCoding.decoder().decode(RoomAnnotations.self, from: try JSONCoding.encoder().encode(annotations))
        XCTAssertEqual(decoded.openingDetails(for: OpeningTestRooms.southDoorID)?.swingFlipped, true)
        XCTAssertEqual(decoded, annotations)
    }

    func testAnOldLogFreeRoomHasAnEmptyLog() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: OpeningTestRooms.start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let log = try await store.loadOpeningStateLog(projectID: project.id, roomID: room.id)
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testTheEditorRenamesAndFlipsThroughTheAnnotationEditor() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: OpeningTestRooms.start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
        try await editor.renameOpening(surfaceID: OpeningTestRooms.southDoorID, to: "  Hall door  ")
        try await editor.flipOpening(surfaceID: OpeningTestRooms.southDoorID, hinge: true)
        try await editor.flipOpening(surfaceID: OpeningTestRooms.southDoorID, hinge: false)
        try await editor.flipOpening(surfaceID: OpeningTestRooms.southDoorID, hinge: false)
        let saved = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertEqual(saved.openingDetails(for: OpeningTestRooms.southDoorID), OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "Hall door", hingeFlipped: true, swingFlipped: false))
        try await editor.renameOpening(surfaceID: OpeningTestRooms.southDoorID, to: " ")
        let cleared = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertNil(cleared.openingDetails(for: OpeningTestRooms.southDoorID)?.name)
    }
}
