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

    // MARK: Files with a version of their own

    /// The same file with only its `schemaVersion` changed.
    private func withVersion(_ version: Int, _ data: Data) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["schemaVersion"] = version
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func assertNewestReadsAndNextIsRefused<T: Codable & SchemaVersionedDocument>(_ document: T, file: String, line: UInt = #line) throws {
        let data = try JSONCoding.encoder().encode(document)
        let newest = T.currentSchemaVersion
        XCTAssertNoThrow(try SchemaMigration.decode(T.self, from: withVersion(newest, data), file: file), file, line: line)
        XCTAssertNoThrow(try SchemaMigration.decode(T.self, from: withVersion(1, data), file: file), "\(file): an older file still reads", line: line)
        assertThrows(.unsupportedSchemaVersion(found: newest + 1, file: file), line: line) {
            _ = try SchemaMigration.decode(T.self, from: withVersion(newest + 1, data), file: file)
        }
    }

    /// A file with a version of its own (airflow.json 4, the answers 3, the candidates and the sidecars 2, the scan marks
    /// still 1) reads up to that version, never the one after it (a newer app's file is
    /// refused, not half read and then overwritten).
    func testEachFileWithItsOwnVersionReadsItsNewestAndRefusesTheNext() throws {
        try assertNewestReadsAndNextIsRefused(AirflowDocument(roomID: UUID()), file: "airflow.json")
        try assertNewestReadsAndNextIsRefused(HVACAnswerLog(), file: HVACAnswerLog.fileName)
        try assertNewestReadsAndNextIsRefused(HVACCandidatesDocument(roomID: UUID(), candidates: []), file: "hvac-candidates.json")
        try assertNewestReadsAndNextIsRefused(HVACScanMarksDocument(roomID: UUID(), marks: []), file: "scan-marks.json")
        try assertNewestReadsAndNextIsRefused(SyncTestFixtures.scanSidecar(), file: "frame-0001.json")
    }

    /// The version of one file is not lent to another: a project.json at airflow.json's newest version is refused.
    func testAFileWithoutAVersionOfItsOwnRefusesAnotherFilesVersion() {
        let version = AirflowDocument.currentSchemaVersion
        assertThrows(.unsupportedSchemaVersion(found: version, file: "project.json")) {
            _ = try SchemaMigration.decode(Project.self, from: self.json("{\"schemaVersion\": \(version)}"), file: "project.json")
        }
    }
}
