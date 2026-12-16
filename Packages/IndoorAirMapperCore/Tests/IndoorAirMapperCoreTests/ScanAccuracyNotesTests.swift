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
        // The line review of 2026-12-16: the share the check asks for today (rule 2), not the 10 percent of rule 1, and
        // the median the rule also asks for.
        XCTAssertTrue(text.contains("at least \(Int((ScanAlignmentRule.ofToday.minimumShare * 100).rounded())) percent of them"), text)
        XCTAssertTrue(text.contains("half of them within \(Int((ScanAlignmentRule.ofToday.largestMedianMeters * 100).rounded())) cm"), text)
        XCTAssertTrue(text.contains("at least \(ScanAlignmentConstants.minimumAgreeingCount) of them"))
        XCTAssertTrue(text.contains("scan-alignment.json"))
        XCTAssertTrue(text.contains("userOverride"))
        XCTAssertTrue(text.contains("acknowledgedUnchecked"))
    }

    /// Audit GEOM-9: while the frame is held, an offset above the trigger is put back on the marker by the app itself,
    /// and the frame counts as held again after the stable readings, with no position check. Only the correction from
    /// the room model is switched off.
    func testTheSectionSaysTheAppPutsTheFrameBackOnTheMarkerByItself() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        XCTAssertFalse(text.contains("does not move the frame by itself"), text)
        XCTAssertFalse(text.contains("placing closes until the position check against the room model passes again"), text)
        XCTAssertTrue(text.contains("When a scan ends, the app sets a marker on the origin of the scan."), text)
        XCTAssertTrue(text.contains("the app puts the frame back on the marker by itself"), text)
        XCTAssertTrue(text.contains("\(WorldFrameConstants.requiredStableReadings) readings in a row"), text)
        // Task 118: on a later visit the app does line the frame up with the scan, within limits.
        XCTAssertFalse(text.contains("The app never moves the frame to fit the room model."), text)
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
