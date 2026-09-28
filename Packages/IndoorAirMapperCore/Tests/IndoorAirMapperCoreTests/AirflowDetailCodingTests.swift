import XCTest
@testable import IndoorAirMapperCore

/// airflow.json stays at schemaVersion 1: the detail fields are optional, so files written before
/// them still load, and new files still read as version 1.
final class AirflowDetailCodingTests: XCTestCase {
    private let oldFile = """
    {
      "schemaVersion": 1,
      "roomID": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
      "settings": {"isEnabled": true, "disclaimerAcknowledged": true, "showStreamlines": true, "gridResolutionMeters": 0.35},
      "estimate": {
        "label": "Estimated Air Movement",
        "provenance": {"method": "qualitativePotentialField", "estimated": true, "measured": false},
        "arrows": [],
        "streamlines": [{"sourceHVACID": "7F9619FF-8B86-D011-B42D-00C04FC964FF", "points": [{"x": 0, "y": 2.7, "z": 0}, {"x": 0.1, "y": 2.6, "z": 0}], "termination": "hitWall"}],
        "generatedAt": "2026-09-27T12:00:00Z"
      }
    }
    """

    func testFileWithoutDetailFieldsLoadsWithNormalDetail() throws {
        let document = try JSONCoding.decoder().decode(AirflowDocument.self, from: Data(oldFile.utf8))
        XCTAssertEqual(document.schemaVersion, 1)
        XCTAssertEqual(document.settings.detail, .normal)
        XCTAssertTrue(document.settings.showStreamlines)
        XCTAssertEqual(document.estimate?.streamlines.count, 1)
    }

    func testDetailRoundTripsAndKeepsSchemaVersionOne() throws {
        for detail in AirflowDetail.allCases {
            var document = AirflowDocument(roomID: UUID())
            document.settings.detail = detail
            let data = try JSONCoding.encoder().encode(document)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["schemaVersion"] as? Int, 1)
            XCTAssertEqual((object["settings"] as? [String: Any])?["detail"] as? String, detail.rawValue)
            XCTAssertEqual(try JSONCoding.decoder().decode(AirflowDocument.self, from: data), document)
        }
    }
}
