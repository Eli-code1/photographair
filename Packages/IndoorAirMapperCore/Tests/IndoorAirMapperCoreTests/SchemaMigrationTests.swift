import XCTest
@testable import IndoorAirMapperCore

final class SchemaMigrationTests: XCTestCase {
    private func json(_ text: String) -> Data {
        Data(text.utf8)
    }

    private func assertThrows(_ expected: PersistenceError, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        do {
            try body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PersistenceError, expected, file: file, line: line)
        }
    }

    func testReadsSchemaVersionOne() throws {
        let version = try SchemaMigration.schemaVersion(in: json(#"{"schemaVersion": 1, "other": true}"#), file: "project.json")
        XCTAssertEqual(version, 1)
    }

    func testMissingSchemaVersionIsCorrupt() {
        assertThrows(.corruptFile(file: "project.json")) {
            _ = try SchemaMigration.schemaVersion(in: json(#"{"name": "A"}"#), file: "project.json")
        }
    }

    func testNonIntegerSchemaVersionIsCorrupt() {
        assertThrows(.corruptFile(file: "room.json")) {
            _ = try SchemaMigration.schemaVersion(in: json(#"{"schemaVersion": "1"}"#), file: "room.json")
        }
    }

    func testTruncatedAndNonObjectDataIsCorrupt() {
        for text in [#"{"schemaVersion": 1, "na"#, "", "[1, 2]", "not json"] {
            assertThrows(.corruptFile(file: "annotations.json")) {
                _ = try SchemaMigration.schemaVersion(in: json(text), file: "annotations.json")
            }
        }
    }

    func testDecodesVersionOne() throws {
        let roomID = UUID()
        let data = try JSONCoding.encoder().encode(AirflowDocument(roomID: roomID))
        let decoded = try SchemaMigration.decode(AirflowDocument.self, from: data, file: "airflow.json")
        XCTAssertEqual(decoded, AirflowDocument(roomID: roomID))
    }

    func testFutureVersionThrowsUnsupported() {
        assertThrows(.unsupportedSchemaVersion(found: 99, file: "project.json")) {
            _ = try SchemaMigration.decode(Project.self, from: json(#"{"schemaVersion": 99}"#), file: "project.json")
        }
    }

    func testVersionZeroThrowsUnsupported() {
        assertThrows(.unsupportedSchemaVersion(found: 0, file: "project.json")) {
            _ = try SchemaMigration.decode(Project.self, from: json(#"{"schemaVersion": 0}"#), file: "project.json")
        }
    }

    func testVersionOneWithWrongShapeIsCorrupt() {
        assertThrows(.corruptFile(file: "project.json")) {
            _ = try SchemaMigration.decode(Project.self, from: json(#"{"schemaVersion": 1, "name": 5}"#), file: "project.json")
        }
    }

    func testNonFiniteTransformIsCorrupt() throws {
        let sampler = SamplerAnnotation(
            samplerID: "TEST-001",
            transform: .identity,
            createdAt: Date(timeIntervalSince1970: 1_790_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_790_000_000),
            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        let data = try JSONCoding.encoder().encode(RoomAnnotations(roomID: UUID(), samplers: [sampler]))
        let original = String(decoding: data, as: UTF8.self)
        // JSON has no NaN literal, so a hand edit that breaks a matrix shows up as a wrong element count.
        let text = original.replacingOccurrences(of: "\"matrix\" : [\n", with: "\"matrix\" : [\n1,\n")
        XCTAssertNotEqual(text, original)
        assertThrows(.corruptFile(file: "annotations.json")) {
            _ = try SchemaMigration.decode(RoomAnnotations.self, from: json(text), file: "annotations.json")
        }
    }
}
