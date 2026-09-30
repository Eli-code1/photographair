import XCTest
@testable import IndoorAirMapperCore

/// "About this guidance": the ten principles in short form, built from the guidance table.
final class PlacementGuidanceAboutTests: XCTestCase {
    private let g = PlacementGuidance.generalGuidance

    func testTenPrinciplesInOrderWithTheirTitles() {
        let about = g.about
        XCTAssertEqual(about.map(\.principle), PlacementPrinciple.allCases)
        XCTAssertEqual(about.map(\.title), PlacementPrinciple.allCases.map(\.title))
        XCTAssertTrue(about.allSatisfy { !$0.text.isEmpty })
    }

    func testNameAndVersionComeFromTheTable() {
        // Version 6 since task 49.
        XCTAssertEqual(g.nameAndVersion, "generalGuidance, version 6")
        var changed = g
        changed.name = "other"
        changed.version = 7
        XCTAssertEqual(changed.nameAndVersion, "other, version 7")
    }

    func testTheNumbersComeFromTheTable() throws {
        let breathing = try XCTUnwrap(g.about.first { $0.principle == .breathingHeight }).text
        XCTAssertEqual(breathing, "Intake 1.0 to 1.5 m above the floor, 1.2 m when the height can be chosen. Never below 0.7 m or above 1.8 m.")
        var changed = g
        changed.bestIntakeHeightMeters = 1.3
        changed.supplyPreferredFromMeters = 2.5
        XCTAssertTrue(try XCTUnwrap(changed.about.first { $0.principle == .breathingHeight }).text.contains("1.3 m when"))
        XCTAssertTrue(try XCTUnwrap(changed.about.first { $0.principle == .supplyStream }).text.contains("2.5 m"))
    }

    func testNoScorePercentOrDash() {
        for entry in g.about {
            XCTAssertFalse(entry.text.contains("%"), entry.text)
            XCTAssertFalse(entry.text.contains("\u{2014}"), entry.text)
            XCTAssertFalse(entry.text.lowercased().contains("score"), entry.text)
        }
    }
}
