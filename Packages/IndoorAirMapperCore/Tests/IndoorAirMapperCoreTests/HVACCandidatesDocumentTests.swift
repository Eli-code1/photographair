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
        XCTAssertEqual(Set(object.keys), ["schemaVersion", "roomID", "candidates", "thumbnails"])
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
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
        let json = #"{"schemaVersion": 2, "roomID": "B3D13A10-0000-4000-8000-000000000002", "candidates": []}"#
        XCTAssertThrowsError(try HVACCandidatesDocument.decode(from: Data(json.utf8))) { error in
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(found: 2, file: "hvac-candidates.json"))
        }
    }

    func testCorruptFileIsReportedAsCorrupt() {
        XCTAssertThrowsError(try HVACCandidatesDocument.decode(from: Data("{not json".utf8))) { error in
            XCTAssertEqual(error as? PersistenceError, .corruptFile(file: "hvac-candidates.json"))
        }
    }
}
