import XCTest
@testable import IndoorAirMapperCore

/// Verifies the checked-in fixtures (spec §109) are present in the test bundle and still decode to
/// the contract types, so a future schema change cannot silently leave them stale.
final class FixtureFileTests: XCTestCase {
    /// `sample-hvac-candidates.json` is not one of the named Codable roots elsewhere in the app; its
    /// shape is only specified here, in the fixture itself.
    private struct HVACCandidatesFixtureFile: Decodable {
        let schemaVersion: Int
        let roomID: UUID
        let candidates: [HVACCandidate]
    }

    private func fixtureData(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"), file: file, line: line)
        return try Data(contentsOf: url)
    }

    func testSampleProjectDecodesToProject() throws {
        let project = try JSONCoding.decoder().decode(Project.self, from: try fixtureData("sample-project"))
        XCTAssertEqual(project.name, DemoClassroom.projectName)
        XCTAssertEqual(project.roomIDs.count, 1)
    }

    func testSampleRoomDecodesToRoomRecord() throws {
        let room = try JSONCoding.decoder().decode(RoomRecord.self, from: try fixtureData("sample-room"))
        XCTAssertEqual(room.geometrySource, .fixture)
        XCTAssertEqual(room.scanStatus, .complete)
    }

    func testSampleAnnotationsDecodesToRoomAnnotations() throws {
        let annotations = try JSONCoding.decoder().decode(RoomAnnotations.self, from: try fixtureData("sample-annotations"))
        XCTAssertEqual(annotations.samplers.count, 2)
        XCTAssertEqual(annotations.hvac.count, 3)
    }

    func testSampleRoomGeometryDecodesToRoomGeometry() throws {
        let geometry = try JSONCoding.decoder().decode(RoomGeometry.self, from: try fixtureData("sample-room-geometry"))
        XCTAssertEqual(geometry.source, .fixture)
        XCTAssertEqual(geometry.surfaces.filter { $0.kind == .wall }.count, 4)
        XCTAssertEqual(geometry.objects.count, 2)
        XCTAssertEqual(geometry.dimensions?.floorAreaSquareMeters, 48)
    }

    func testSampleHVACCandidatesDecodesToCandidateList() throws {
        let file = try JSONCoding.decoder().decode(HVACCandidatesFixtureFile.self, from: try fixtureData("sample-hvac-candidates"))
        XCTAssertEqual(file.schemaVersion, SchemaVersion.current)
        XCTAssertEqual(file.candidates.count, 3)
    }

    func testFixturesWereGeneratedFromDemoClassroom() throws {
        let generated = DemoClassroom.make(now: Date(timeIntervalSince1970: 1_790_000_000))
        let project = try JSONCoding.decoder().decode(Project.self, from: try fixtureData("sample-project"))
        XCTAssertEqual(project.id, generated.project.id)
        XCTAssertEqual(project.createdAt, generated.project.createdAt)

        let room = try JSONCoding.decoder().decode(RoomRecord.self, from: try fixtureData("sample-room"))
        XCTAssertEqual(room.id, generated.room.id)

        let annotations = try JSONCoding.decoder().decode(RoomAnnotations.self, from: try fixtureData("sample-annotations"))
        XCTAssertEqual(annotations.roomID, generated.room.id)
        XCTAssertEqual(Set(annotations.samplers.map(\.samplerID)), Set(generated.annotations.samplers.map(\.samplerID)))
        XCTAssertEqual(annotations.samplers.map(\.samplerType), generated.annotations.samplers.map(\.samplerType))
    }
}
