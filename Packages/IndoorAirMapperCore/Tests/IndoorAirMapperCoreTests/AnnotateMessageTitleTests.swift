import XCTest
@testable import IndoorAirMapperCore

/// Audit ANNO-8: every message of the camera screen showed under the title "Not Placed", also over a move that was
/// saved; and a save that failed said "try again" twice.
final class AnnotateMessageTitleTests: XCTestCase {
    func testEachMessageHasATitleThatFitsIt() {
        XCTAssertEqual(AnnotateMessageTitle.title(for: VentRelocation.movedToDifferentSurfaceMessage), "Vent Moved")
        XCTAssertEqual(AnnotateMessageTitle.title(for: AppWords.placedNotReadable("the file is damaged")), "Couldn't Read")
        XCTAssertEqual(AnnotateMessageTitle.title(for: AnnotateSaveFailure.message(for: PersistenceError.writeFailed(file: "annotations.json", reason: "the disk is full"))), "Not Saved")
        XCTAssertEqual(AnnotateMessageTitle.title(for: AnnotateMarkingTexts.cannotPlaceNowMessage), AppWords.notPlacedTitle)
    }

    func testASaveFailureSaysTryAgainOnce() {
        for error in [PersistenceError.writeFailed(file: "annotations.json", reason: "the disk is full"), .invalidData(reason: "the size isn't a number")] {
            let text = AnnotateSaveFailure.message(for: error)
            XCTAssertEqual(text.lowercased().components(separatedBy: "try again").count - 1, 1, text)
            XCTAssertFalse(text.contains("\u{2014}"))
        }
        let other = AnnotateSaveFailure.message(for: CocoaError(.fileWriteUnknown))
        XCTAssertTrue(other.hasPrefix("The change couldn't be saved"), other)
        XCTAssertEqual(other.lowercased().components(separatedBy: "try again").count - 1, 1, other)
    }
}
