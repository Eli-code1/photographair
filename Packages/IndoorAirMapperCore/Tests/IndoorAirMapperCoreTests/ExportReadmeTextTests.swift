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

    // MARK: How the text is set

    private var lines: [String] {
        readme.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// The lines from the heading `heading` up to the next heading in capitals.
    private func section(_ heading: String) throws -> [String] {
        let all = lines
        let start = try XCTUnwrap(all.firstIndex(of: heading), "\(heading) is missing")
        let isHeading: (String) -> Bool = { line in
            line.count > 3 && line == line.uppercased() && line.contains { $0.isLetter } && !line.hasPrefix(" ")
        }
        let end = all[(start + 1)...].firstIndex(where: isHeading) ?? all.endIndex
        return Array(all[(start + 1)..<end])
    }

    func testNoLineIsLongerThanNinetyCharacters() {
        for line in lines {
            XCTAssertLessThanOrEqual(line.count, 90, line)
        }
    }

    func testNoLineHoldsOnlySpacesAndNoLineEndsWithASpace() {
        for (number, line) in lines.enumerated() {
            XCTAssertFalse(!line.isEmpty && line.allSatisfy { $0 == " " }, "line \(number + 1) is only spaces")
            XCTAssertFalse(line.hasSuffix(" "), "line \(number + 1) ends with a space: \(line)")
        }
    }

    func testEveryParagraphOfPositionAccuracyStartsAtTheLeftEdge() throws {
        let accuracy = try section("POSITION ACCURACY")
        XCTAssertGreaterThan(accuracy.filter { !$0.isEmpty }.count, 10)
        for line in accuracy where !line.isEmpty {
            XCTAssertFalse(line.hasPrefix(" "), "indented: \(line)")
        }
        // Nothing of the text was lost when it was broken into lines.
        let flowed = accuracy.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let source = ScanAccuracyNotes.exportReadmeSection()
            .replacingOccurrences(of: "Position accuracy\n\n", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertEqual(flowed, source)
    }

    func testListOfFilesNamesEveryFileOfARoom() throws {
        let files = try section("FILES").joined(separator: "\n")
        for name in ["room.json", "annotations.json", "samplers.csv", "hvac.csv", "airflow.json", "opening-states.csv", "opening-states.json", "co2-readings.csv", "room.usdz", "room-geometry.json", "captured-room.json", "captured-room-data.json", "scan-alignment.json", "photos/", "training/"] {
            XCTAssertTrue(files.contains(name), "FILES does not list \(name)")
        }
    }

    func testExplainsTheReferencePhotoOfAVent() {
        let flowed = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flowed.contains("referencePhotoPath"))
        XCTAssertTrue(flowed.contains("relative to the room folder"))
        XCTAssertTrue(flowed.contains("null when no picture was kept"))
    }

    func testSaysThatHingeAndSwingAreAChoiceForTheDrawing() {
        let flowed = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flowed.contains("hingeFlipped"))
        XCTAssertTrue(flowed.contains("swingFlipped"))
        XCTAssertTrue(flowed.contains("the user's choice for the drawing. They are not a measurement."))
        XCTAssertTrue(flowed.contains("annotations.json lists under openings"))
    }

    func testSaysWhereTheAreaOfAVentComesFrom() {
        let flowed = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(flowed.contains("areaSquareMeters is the width times the height of the vent as recorded, computed by the app"), flowed)
        XCTAssertTrue(flowed.contains("absent when a side is not known"))
    }

    func testDistinguishesFittedBackgroundFromSourceAndSketchFromObservation() {
        let text = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(text.contains("air.exchange.ratePerHour estimates CO2 dilution"))
        XCTAssertTrue(text.contains("The outdoor share is unknown."))
        XCTAssertTrue(text.contains("legacy incomingAir codes describe this background only"))
        XCTAssertTrue(text.contains("room-wide field filtered in plan view"))
        XCTAssertTrue(text.contains("supply paths within 0.375 m in 3D"))
    }

    func testExplainsEveryOptionalKeyOfTheAirflowEstimate() {
        for key in ["driftStartIndex", "lengthMeters", "notEstimatedMarks", "gridArrows", "ventNotes", "drawRings", "roomAirMixedLabelPosition"] {
            XCTAssertTrue(readme.contains(key), "README does not explain \(key)")
        }
        for kind in AirflowVentNoteKind.allCases {
            XCTAssertTrue(readme.contains(kind.rawValue), "README does not explain \(kind.rawValue)")
        }
    }

    func testExplainsTheWallDirectionsOfTheScanCheck() {
        let flowed = readme.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for key in ["result.directions", "facingDegrees"] {
            XCTAssertTrue(flowed.contains(key), "README does not explain \(key)")
        }
        XCTAssertTrue(flowed.contains("Walls that face each other are two directions."))
        XCTAssertTrue(flowed.contains("Counted as what was seen during the scan"))
    }
}
