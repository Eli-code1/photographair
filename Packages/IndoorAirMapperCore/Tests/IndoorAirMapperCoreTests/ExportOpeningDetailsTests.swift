import XCTest
@testable import IndoorAirMapperCore

/// The name a user gave a door or window, and the two flips of how it is drawn, are in
/// annotations.json of the export. The flips are a choice for the drawing, not a measurement.
final class ExportOpeningDetailsTests: ExportServiceTestCase {
    /// `geometry` nil exports a room that has no room model at all.
    private func exportedAnnotations(
        details: [OpeningAnnotation],
        geometry: RoomGeometry? = try? OpeningTestRooms.classroom(),
        stored: ((RoomAnnotations) -> Void)? = nil
    ) async throws -> (json: [String: Any], text: String) {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        if let geometry {
            try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
        } else {
            try await store.deleteGeometry(projectID: project.id, roomID: room.id)
        }
        var annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        for detail in details {
            annotations.setOpeningDetails(detail)
        }
        try await store.saveAnnotations(annotations, projectID: project.id)
        let result = try await makeService(store).exportProject(id: project.id)
        stored?(try await store.loadAnnotations(projectID: project.id, roomID: room.id))
        return (try jsonObject(result, "rooms/room-214/annotations.json"), try text(result, "rooms/room-214/annotations.json"))
    }

    // MARK: Details of a door that the room model no longer has

    /// A surface ID of the scan before a rescan. The room model of today does not have it.
    private let goneID = UUID(uuidString: "0A300000-0000-4000-8000-0000000000FF") ?? UUID()

    func testDetailsOfADoorThatIsNotInTheRoomModelAreLeftOut() async throws {
        var kept: RoomAnnotations?
        let (json, text) = try await exportedAnnotations(
            details: [
                OpeningAnnotation(surfaceID: goneID, name: "Door before the rescan", hingeFlipped: true),
                OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "Hall door"),
            ],
            stored: { kept = $0 }
        )

        let openings = try XCTUnwrap(json["openings"] as? [[String: Any]])
        XCTAssertEqual(openings.compactMap { $0["surfaceID"] as? String }, [OpeningTestRooms.southDoorID.uuidString])
        XCTAssertFalse(text.contains(goneID.uuidString))
        XCTAssertFalse(text.contains("Door before the rescan"))
        // The stored data is not touched: the entry is still there after the export.
        XCTAssertEqual(kept?.openingDetails(for: goneID)?.name, "Door before the rescan")
        XCTAssertEqual(kept?.openings?.count, 2)
    }

    func testListIsLeftOutWhenEveryEntryNamesADoorThatIsGone() async throws {
        let (json, text) = try await exportedAnnotations(details: [OpeningAnnotation(surfaceID: goneID, swingFlipped: true)])
        XCTAssertNil(json["openings"])
        XCTAssertFalse(text.contains("swingFlipped"))
    }

    func testDetailsOfASurfaceThatIsNoDoorOrWindowAreLeftOut() async throws {
        let geometry = try OpeningTestRooms.classroom()
        let wall = try XCTUnwrap(geometry.surfaces.first { $0.kind == .wall })
        let (json, _) = try await exportedAnnotations(details: [OpeningAnnotation(surfaceID: wall.id, name: "A wall")])
        XCTAssertNil(json["openings"])
    }

    func testRoomWithoutARoomModelExportsNoDetails() async throws {
        var kept: RoomAnnotations?
        let (json, _) = try await exportedAnnotations(
            details: [OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "Hall door")],
            geometry: nil,
            stored: { kept = $0 }
        )
        XCTAssertNil(json["openings"])
        XCTAssertEqual(kept?.openings?.count, 1)
    }

    func testDetailsOfDoorsAndWindowsAreExported() async throws {
        let (json, _) = try await exportedAnnotations(details: [
            OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: "Hall door", hingeFlipped: true),
            OpeningAnnotation(surfaceID: OpeningTestRooms.eastWindowID, swingFlipped: true),
        ])

        let openings = try XCTUnwrap(json["openings"] as? [[String: Any]])
        XCTAssertEqual(openings.count, 2)
        let door = try XCTUnwrap(openings.first { $0["surfaceID"] as? String == OpeningTestRooms.southDoorID.uuidString })
        XCTAssertEqual(door["name"] as? String, "Hall door")
        XCTAssertEqual(door["hingeFlipped"] as? Bool, true)
        XCTAssertNil(door["swingFlipped"], "a flip that was not made is left out")
        XCTAssertEqual(Set(door.keys), ["surfaceID", "name", "hingeFlipped"])

        let window = try XCTUnwrap(openings.first { $0["surfaceID"] as? String == OpeningTestRooms.eastWindowID.uuidString })
        XCTAssertEqual(Set(window.keys), ["surfaceID", "swingFlipped"])
        XCTAssertEqual(window["swingFlipped"] as? Bool, true)
    }

    func testListIsLeftOutWhenNoDoorOrWindowHasDetails() async throws {
        let (json, text) = try await exportedAnnotations(details: [])
        XCTAssertNil(json["openings"])
        XCTAssertFalse(text.contains("openings"))
        XCTAssertFalse(text.contains("hingeFlipped"))
    }

    func testDetailsThatAreAllDefaultsAreNotExported() async throws {
        let (json, _) = try await exportedAnnotations(details: [OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID)])
        XCTAssertNil(json["openings"])
    }

    func testAnOlderExportWithoutTheListStillReads() throws {
        let older = """
        {"schemaVersion":1,"coordinateUnits":"meters","coordinateSystem":"x","roomID":"6C3DF0DE-BF6F-489C-8AE0-7905AE39D8AE",
        "roomName":"Room 214","samplers":[],"hvac":[],"photos":[],"measurements":[],"referencePoints":[]}
        """
        let document = try JSONCoding.decoder().decode(ExportAnnotationsDocument.self, from: Data(older.utf8))
        XCTAssertNil(document.openings)
    }

    func testTextTheUserTypedAsANameIsWrittenAsItIs() async throws {
        let name = "Door \"A\", to the hall\nsecond line"
        let (json, _) = try await exportedAnnotations(details: [OpeningAnnotation(surfaceID: OpeningTestRooms.southDoorID, name: name)])
        let openings = try XCTUnwrap(json["openings"] as? [[String: Any]])
        XCTAssertEqual(openings.first?["name"] as? String, name)
    }
}
