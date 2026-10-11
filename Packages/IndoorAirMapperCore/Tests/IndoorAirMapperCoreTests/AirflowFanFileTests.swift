import XCTest
@testable import IndoorAirMapperCore

/// Task 50, point 5: the new picture has its own method name and a newer airflow.json schema. Older files are
/// read as before and keep their own picture until the user turns the estimate off and on.
final class AirflowFanFileTests: XCTestCase {
    private static let oldFile = #"""
    {"schemaVersion": 1, "roomID": "7F9619FF-8B86-D011-B42D-00C04FC964FF",
     "settings": {"isEnabled": true, "disclaimerAcknowledged": true, "showStreamlines": true, "gridResolutionMeters": 0.5, "detail": "normal"},
     "estimate": {"label": "Estimated Air Movement",
       "provenance": {"method": "qualitativePotentialField", "estimated": true, "measured": false},
       "arrows": [],
       "streamlines": [{"sourceHVACID": "7F9619FF-8B86-D011-B42D-00C04FC964FF", "points": [{"x": 0, "y": 1, "z": 0}, {"x": 1, "y": 1, "z": 0}, {"x": 2, "y": 1, "z": 0}],
                        "termination": "reachedSink", "kind": "supplyDischarge", "driftStartIndex": 1}],
       "generatedAt": "2026-09-27T10:00:00Z"}}
    """#

    func testTheNewEstimateNamesItsMethodAndNeverClaimsAMeasurement() throws {
        XCTAssertEqual(AirflowProvenance().method, "qualitativeFanAndDraw")
        XCTAssertEqual(AirflowProvenance.fanAndDrawMethod, "qualitativeFanAndDraw")
        let estimate = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
        XCTAssertEqual(estimate.provenance.method, "qualitativeFanAndDraw")
        XCTAssertTrue(estimate.provenance.estimated)
        XCTAssertFalse(estimate.provenance.measured)
        XCTAssertTrue(estimate.isFanAndDraw)
    }

    func testAirflowJSONHasANewerSchema() throws {
        XCTAssertEqual(AirflowDocument.currentSchemaVersion, 2)
        XCTAssertGreaterThan(AirflowDocument.currentSchemaVersion, SchemaVersion.current)
        let document = AirflowDocument(roomID: UUID())
        XCTAssertEqual(document.schemaVersion, 2)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONCoding.encoder().encode(document)) as? [String: Any])
        XCTAssertEqual(object["schemaVersion"] as? Int, 2)
    }

    func testAnOldFileIsReadAsBeforeAndKeepsItsPicture() throws {
        let document = try JSONCoding.decoder().decode(AirflowDocument.self, from: Data(Self.oldFile.utf8))
        XCTAssertEqual(document.schemaVersion, 1)
        let estimate = try XCTUnwrap(document.estimate)
        XCTAssertEqual(estimate.provenance.method, "qualitativePotentialField")
        XCTAssertFalse(estimate.isFanAndDraw)
        XCTAssertEqual(estimate.streamlines.first?.termination, .reachedSink)
        XCTAssertEqual(estimate.streamlines.first?.driftStartIndex, 1)
        XCTAssertNil(estimate.drawRings)
        // Task 55 (review B, I3): its old picture does not match the legend, so it is drawn again.
        XCTAssertTrue(ReviewAirflowPolicy.recomputesWhenOpened(document), "worked out again when the room opens")
    }

    func testANewOrMissingEstimateIsWorkedOutWhenTheRoomOpens() throws {
        XCTAssertTrue(ReviewAirflowPolicy.recomputesWhenOpened(AirflowDocument(roomID: UUID())))
        var document = AirflowDocument(roomID: UUID())
        document.estimate = AirflowEstimate(arrows: [], streamlines: [], generatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(ReviewAirflowPolicy.recomputesWhenOpened(document))
    }

    func testANewEstimateInAnOldFileRaisesItsSchema() throws {
        var document = try JSONCoding.decoder().decode(AirflowDocument.self, from: Data(Self.oldFile.utf8))
        document.estimate = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
        XCTAssertEqual(document.schemaVersion, 2)
    }

    func testVersionTwoIsReadOnlyForAirflowJSON() throws {
        let airflow = try JSONCoding.encoder().encode(AirflowDocument(roomID: UUID()))
        XCTAssertEqual(try SchemaMigration.decode(AirflowDocument.self, from: airflow, file: "airflow.json").schemaVersion, 2)
        var annotations = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONCoding.encoder().encode(RoomAnnotations(roomID: UUID()))) as? [String: Any])
        annotations["schemaVersion"] = 2
        let data = try JSONSerialization.data(withJSONObject: annotations)
        XCTAssertThrowsError(try SchemaMigration.decode(RoomAnnotations.self, from: data, file: "annotations.json"))
    }

    func testTheExportSaysWhatThePictureClaimsAndWhatNot() {
        let readme = ExportReadme.text(projectName: "Example", appVersion: "1.0", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("qualitativeFanAndDraw"))
        XCTAssertTrue(readme.contains("fades out"))
        XCTAssertTrue(readme.contains("one grille width"))
        XCTAssertTrue(readme.contains("mixed"))
        XCTAssertTrue(readme.contains("qualitativePotentialField"), "older files are still explained")
    }
}
