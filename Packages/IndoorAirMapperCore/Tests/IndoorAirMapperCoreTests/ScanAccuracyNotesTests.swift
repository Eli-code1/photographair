import XCTest
@testable import IndoorAirMapperCore

final class ScanAccuracyNotesTests: XCTestCase {
    func testTheSectionNamesTheTriggerValuesFromTheConstants() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        let centimeters = Int((WorldFrameConstants.heldTriggerPositionMeters * 100).rounded())
        let degrees = String(format: "%.1f", WorldFrameConstants.heldTriggerYawDegrees)

        XCTAssertTrue(text.hasPrefix("Position accuracy"))
        XCTAssertTrue(text.contains("\(centimeters) cm"), text)
        XCTAssertTrue(text.contains("\(degrees) degrees"), text)
    }

    func testTheSectionNamesTheToleranceAfterACorrection() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        let millimeters = Int((WorldFrameConstants.stablePositionToleranceMeters * 1000).rounded())
        let degrees = String(format: "%.2f", WorldFrameConstants.stableYawToleranceDegrees)
        XCTAssertTrue(text.contains("\(millimeters) mm"), text)
        XCTAssertTrue(text.contains("\(degrees) degrees"), text)
    }

    func testTheSectionGivesTheWorstCaseForTheExampleDistances() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        for distance in ScanAccuracyNotes.exampleDistancesMeters {
            let error = WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: distance)
            let expected = "\(Int((error * 100).rounded())) cm at \(Int(distance)) m"
            XCTAssertTrue(text.contains(expected), "missing \"\(expected)\" in: \(text)")
        }
    }

    func testTheSectionNamesTheAlignmentCheckValues() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        XCTAssertTrue(text.contains("\(Int(ScanAlignmentConstants.toleranceMeters * 100)) cm"))
        XCTAssertTrue(text.contains("\(Int((ScanAlignmentConstants.minimumAgreeingFraction * 100).rounded())) percent of them"))
        XCTAssertTrue(text.contains("at least \(ScanAlignmentConstants.minimumAgreeingCount) of them"))
        XCTAssertTrue(text.contains("scan-alignment.json"))
        XCTAssertTrue(text.contains("userOverride"))
        XCTAssertTrue(text.contains("acknowledgedUnchecked"))
    }

    func testTheSectionUsesADotAsDecimalSeparatorAndNoLongDashes() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        XCTAssertFalse(text.contains("\u{2014}"))
        XCTAssertFalse(text.contains("0,5"))
    }
}

extension ScanAccuracyNotesTests {
    /// docs/AR-SESSION-RULES.md shows the same section to developers. It must not drift away
    /// from what the export tells its readers.
    func testTheRulesFileContainsTheSameSection() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let rulesFile = repository.appendingPathComponent("docs/AR-SESSION-RULES.md")
        guard let rules = try? String(contentsOf: rulesFile, encoding: .utf8) else {
            throw ReleaseSkipRules.cannotRun("docs/AR-SESSION-RULES.md is not next to this package")
        }
        func normalized(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        XCTAssertTrue(normalized(rules).contains(normalized(ScanAccuracyNotes.exportReadmeSection())))
    }
}
