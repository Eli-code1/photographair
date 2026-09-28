import XCTest
@testable import IndoorAirMapperCore

/// README.txt is what a colleague reads who has only the export. Every word that appears as a
/// value in the files must be explained there, and what it says about the files must be true.
final class ExportReadmeTextTests: XCTestCase {
    private let readme = ExportReadme.text(projectName: "Engineering 214", appVersion: "1.0-test", exportedAt: Date(timeIntervalSince1970: 1_790_000_000))

    func testNamesEveryValueOfTheVentsOwnDetectionMethod() {
        // hvac.csv has a detection_method column, and annotations.json has detectionMethod on the
        // vent itself. Their values are not the ones of provenance.detectionMethod.
        for method in DetectionMethod.allCases {
            XCTAssertTrue(readme.contains(method.rawValue), "README does not explain \(method.rawValue)")
        }
        XCTAssertTrue(readme.contains("detection_method"))
    }

    func testStillNamesEveryValueOfTheProvenanceDetectionMethod() {
        for method in ProvenanceDetectionMethod.allCases {
            XCTAssertTrue(readme.contains(method.rawValue), "README does not explain \(method.rawValue)")
        }
    }

    func testSaysWhichTextFieldsGetTheLeadingQuote() {
        // The list in the README must be the list the CSV writer uses, or a reader strips the
        // wrong characters when reading the file back.
        for (field, name) in [("=SUM(A1)", "="), ("+1", "+"), ("-1", "-"), ("@x", "@"), ("\tx", "a tab"), ("\rx", "a carriage return")] {
            XCTAssertTrue(CSVExporter.escape(field).hasPrefix("'") || CSVExporter.escape(field).hasPrefix("\"'"), "\(name) is not made safe by the writer")
            XCTAssertTrue(readme.contains(name), "README does not name \(name)")
        }
    }

    func testHasNoEmDashes() {
        XCTAssertFalse(readme.contains("\u{2014}"))
    }
}
