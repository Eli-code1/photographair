import XCTest
@testable import IndoorAirMapperCore

/// Design batch B, point 3 (review D, rank 15): the guidance before a scan in three lines with
/// symbols in place of "For best results:" and eight bullets. The ceiling line stays because
/// the vents are there.
final class ScanGuidanceDesignTests: XCTestCase {
    func testThreeLinesWithSymbols() {
        XCTAssertEqual(ScanGuidanceText.title, "Scan the room")
        XCTAssertEqual(ScanGuidanceText.lines.map(\.text), [
            "Walk around the room and point at every wall and the floor.",
            "Look up at the ceiling once, where the vents are.",
            "Move slowly.",
        ])
        XCTAssertEqual(ScanGuidanceText.lines.map(\.symbolName), ["figure.walk", "arrow.up.circle", "tortoise"])
        XCTAssertEqual(Set(ScanGuidanceText.lines.map(\.symbolName)).count, 3, "one symbol each")
    }

    func testTheLinesAreInTheTable() {
        XCTAssertEqual(AppMessage.scanGuidance.kind, .information)
        XCTAssertEqual(AppMessage.scanGuidance.place, .captureScreen)
        XCTAssertEqual(AppMessage.scanGuidance.texts, [ScanGuidanceText.title] + ScanGuidanceText.lines.map(\.text))
        for text in AppMessage.scanGuidance.texts {
            for word in ["feature", "hvac", "tracking", "frame", "\u{2014}", "!", "best results"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
    }

    func testTheSpecificHintsDuringTheScanStay() {
        // F4 cuts only the standing hint; the hints that come when something is missing stay.
        XCTAssertFalse(AppMessage.captureHardlySeen.texts.isEmpty)
        XCTAssertFalse(AppMessage.captureFinishHint.texts.isEmpty)
        XCTAssertEqual(AppMessage.captureLookUp.texts, [ScanLookUpReminder.text])
    }
}
