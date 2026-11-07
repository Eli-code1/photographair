import XCTest
@testable import IndoorAirMapperCore

/// Task 66, point 1: the owner asked whether "Scan Room" is too hidden. The rule says which button
/// is the big one at the top of the room screen and which rows follow it.
final class RoomFirstButtonTests: XCTestCase {
    func testARoomNotYetScannedShowsOnlyScanRoomAsTheBigButton() {
        let layout = RoomFirstButtonRule.layout(isScanned: false, offersAnnotateInAR: false, listsCandidates: true)
        XCTAssertEqual(layout.first, .scanRoom)
        XCTAssertEqual(RoomFirstButtonRule.title(of: layout.first), "Scan Room")
        XCTAssertFalse(layout.showsScanAgainRow)
        XCTAssertFalse(layout.showsAnnotateInAR)
        XCTAssertFalse(layout.showsCandidates)
        XCTAssertFalse(layout.showsReviewRow, "nothing to review before a scan")
    }

    func testAnUnscannedRoomNeverOffersAnnotateEvenWhenTheSessionWouldAllowIt() {
        let layout = RoomFirstButtonRule.layout(isScanned: false, offersAnnotateInAR: true, listsCandidates: true)
        XCTAssertEqual(layout.first, .scanRoom)
        XCTAssertFalse(layout.showsAnnotateInAR)
        XCTAssertFalse(layout.showsCandidates)
    }

    /// The owner, 2026-11-06 (build 82): "I want the button to always be in the white thing even when a sampler
    /// hasn't been placed yet": someone who placed vents was told by a big button to place vents.
    func testAScannedRoomThatCanBeFoundShowsReviewFirstAndPlaceAndScanAgainAsRows() {
        let layout = RoomFirstButtonRule.layout(isScanned: true, offersAnnotateInAR: true, listsCandidates: true)
        XCTAssertEqual(layout.first, .reviewIn3D)
        XCTAssertTrue(layout.showsPlaceRow)
        XCTAssertTrue(layout.showsScanAgainRow)
        XCTAssertEqual(RoomFirstButtonRule.scanAgainTitle, "Scan Again")
        XCTAssertTrue(layout.showsCandidates)
        XCTAssertFalse(layout.showsReviewRow)
        XCTAssertEqual(RoomScreenRules.rows(of: layout), [.vents, .placeSamplersAndVents, .scanAgain])
    }

    func testAScannedRoomThatCannotBeFoundAgainShowsReviewIn3DFirst() {
        let layout = RoomFirstButtonRule.layout(isScanned: true, offersAnnotateInAR: false, listsCandidates: false)
        XCTAssertEqual(layout.first, .reviewIn3D)
        XCTAssertEqual(RoomFirstButtonRule.title(of: layout.first), "Review in 3D")
        XCTAssertTrue(layout.showsScanAgainRow)
        XCTAssertFalse(layout.showsCandidates)
        // Review in 3D is already the big button, so it is not a row as well.
        XCTAssertFalse(layout.showsReviewRow)
    }

    func testARoomWithARoomModelCountsAsScanned() {
        XCTAssertTrue(RoomFirstButtonRule.isScanned(scanStatus: .complete, hasRoomModel: false))
        XCTAssertTrue(RoomFirstButtonRule.isScanned(scanStatus: .notScanned, hasRoomModel: true))
        XCTAssertFalse(RoomFirstButtonRule.isScanned(scanStatus: .notScanned, hasRoomModel: false))
    }

    func testTheProjectScreenOffersScanRoomOnARoomNotYetScanned() {
        XCTAssertEqual(RoomFirstButtonRule.projectRowAction(scanStatus: .notScanned), "Scan Room")
        XCTAssertNil(RoomFirstButtonRule.projectRowAction(scanStatus: .complete))
    }
}
