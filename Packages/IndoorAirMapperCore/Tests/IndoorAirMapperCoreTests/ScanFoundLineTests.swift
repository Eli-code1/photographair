import XCTest
@testable import IndoorAirMapperCore

/// Task 83: what the scan found, said on the scan-finished screen.
final class ScanFoundLineTests: XCTestCase {
    func testEverythingFound() {
        XCTAssertEqual(ScanFoundLine.text(walls: 4, doors: 2, openings: 1, windows: 2),
                       "The scan found 4 walls, 2 doors, 1 open doorway and 2 windows.")
    }

    func testOneOfEach() {
        XCTAssertEqual(ScanFoundLine.text(walls: 1, doors: 1, openings: 0, windows: 1), "The scan found 1 wall, 1 door and 1 window.")
    }

    func testNoDoorsOrWindowsIsSaid() {
        XCTAssertEqual(ScanFoundLine.text(walls: 4, doors: 0, openings: 0, windows: 0), "The scan found 4 walls and no doors or windows.")
    }

    func testOnlyWallsAndWindows() {
        XCTAssertEqual(ScanFoundLine.text(walls: 5, doors: 0, openings: 0, windows: 3), "The scan found 5 walls and 3 windows.")
    }

    func testNothingWhenNoWall() {
        XCTAssertNil(ScanFoundLine.text(walls: 0, doors: 1, openings: 0, windows: 1))
    }

    func testTheWordsTheScreensAvoid() {
        let line = ScanFoundLine.text(walls: 4, doors: 2, openings: 1, windows: 2) ?? ""
        for word in ["tracking", "frame", "coordinate", "relocalize", "features", "\u{2014}"] {
            XCTAssertFalse(line.lowercased().contains(word), word)
        }
    }
}
