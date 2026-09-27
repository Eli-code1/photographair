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
        XCTAssertTrue(text.contains("\(Int(ScanAlignmentConstants.minimumAgreeingFraction * 100)) percent"))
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
