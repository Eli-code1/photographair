import XCTest
@testable import IndoorAirMapperCore

final class HVACCandidatesDocumentTests: XCTestCase {
    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sample-hvac-candidates", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testRootHasSchemaVersionRoomIDAndCandidates() throws {
        let roomID = UUID()
        let document = HVACCandidatesDocument(roomID: roomID, candidates: HVACCandidatesDocument.demo(roomID: roomID).candidates)
        let data = try JSONCoding.encoder().encode(document)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["schemaVersion", "roomID", "candidates", "thumbnails", "unshownCandidates", "dismissedDuringScan"], "task 58 adds the dismissed ones")
        // Task 52: version 2, the look of each picture.
        XCTAssertEqual(object["schemaVersion"] as? Int, 2)
        XCTAssertEqual(try HVACCandidatesDocument.decode(from: data), document)
    }

    func testFixtureFileDecodes() throws {
        let document = try HVACCandidatesDocument.decode(from: try fixtureData())
        XCTAssertEqual(document.candidates.count, 3)
        XCTAssertEqual(document.schemaVersion, SchemaVersion.current)
    }

    /// The seeded demo candidates are the three from the checked-in fixture, moved to the given room.
    func testDemoCandidatesMatchTheFixture() throws {
        let fixture = try HVACCandidatesDocument.decode(from: try fixtureData())
        let roomID = UUID()
        let demo = HVACCandidatesDocument.demo(roomID: roomID)
        XCTAssertEqual(demo.roomID, roomID)
        XCTAssertEqual(demo.candidates, fixture.candidates)
        XCTAssertTrue(demo.candidates.allSatisfy { $0.status == .stable })
    }

    func testNewerSchemaVersionIsRefused() throws {
        let json = #"{"schemaVersion": 3, "roomID": "B3D13A10-0000-4000-8000-000000000002", "candidates": []}"#
        XCTAssertThrowsError(try HVACCandidatesDocument.decode(from: Data(json.utf8))) { error in
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(found: 3, file: "hvac-candidates.json"))
        }
    }

    func testCorruptFileIsReportedAsCorrupt() {
        XCTAssertThrowsError(try HVACCandidatesDocument.decode(from: Data("{not json".utf8))) { error in
            XCTAssertEqual(error as? PersistenceError, .corruptFile(file: "hvac-candidates.json"))
        }
    }

    // MARK: Task 33b

    func testUnshownCandidatesRoundTripAndOldFilesHaveNone() throws {
        let roomID = UUID()
        var unshown = HVACCandidatesDocument.demo(roomID: roomID).candidates[0]
        unshown.status = .seenNotShown
        unshown.observationCount = 2
        let document = HVACCandidatesDocument(roomID: roomID, candidates: [], unshownCandidates: [unshown])
        let decoded = try HVACCandidatesDocument.decode(from: try JSONCoding.encoder().encode(document))
        XCTAssertEqual(decoded.unshownCandidates, [unshown])
        XCTAssertEqual(decoded.unshownCandidates.first?.status, .seenNotShown)
        XCTAssertEqual(try HVACCandidatesDocument.decode(from: try fixtureData()).unshownCandidates, [])
    }

    /// Task 36: a candidate the rules set aside is kept with its reason. Files of task 33b have none.
    func testASetAsideCandidateKeepsItsReasonAndOlderOnesHaveNone() throws {
        let roomID = UUID()
        var drawer = HVACCandidatesDocument.demo(roomID: roomID).candidates[0]
        drawer.status = .seenNotShown
        drawer.setAsideReason = .onFurniture
        let data = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: roomID, candidates: [], unshownCandidates: [drawer]))
        let decoded = try HVACCandidatesDocument.decode(from: data)
        XCTAssertEqual(decoded.unshownCandidates.first?.setAsideReason, .onFurniture)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\"setAsideReason\" : \"onFurniture\""))

        var older = drawer
        older.setAsideReason = nil
        let olderData = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: roomID, candidates: [], unshownCandidates: [older]))
        XCTAssertFalse(String(data: olderData, encoding: .utf8)?.contains("setAsideReason") ?? true)
        XCTAssertNil(try HVACCandidatesDocument.decode(from: olderData).unshownCandidates.first?.setAsideReason)
    }

    func testTheListNeverShowsACandidateThatWasSeenButNotShown() {
        var unshown = HVACCandidatesDocument.demo(roomID: UUID()).candidates[0]
        unshown.status = .seenNotShown
        XCTAssertTrue(HVACCandidateListBuilder.build(candidates: [unshown], context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: RoomAnnotations(roomID: UUID())).isEmpty)
    }
}
