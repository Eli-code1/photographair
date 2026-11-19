import XCTest
@testable import IndoorAirMapperCore

/// Task 66, point 1: the owner asked whether "Scan Room" is too hidden. The rule says which button
/// is the big one at the top of the room screen and which rows follow it.
final class RoomFirstButtonTests: XCTestCase {
    func testARoomNotYetScannedShowsOnlyScanRoomAsTheBigButton() {
        let layout = RoomFirstButtonRule.layout(isScanned: false, offersAnnotateInAR: false, listsCandidates: true)
        XCTAssertEqual(layout.first, .scanRoom)
        XCTAssertEqual(RoomFirstButtonRule.title(of: .scanRoom), "Scan Room")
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
    /// The owner, 2026-11-07 (build 83): "I just wanted to have no big button." A scanned room has every
    /// action as a row: Review in 3D, Possible Vents, Place Samplers and Vents, Scan Again.
    func testAScannedRoomThatCanBeFoundHasNoBigButtonAndEveryActionAsARow() {
        let layout = RoomFirstButtonRule.layout(isScanned: true, offersAnnotateInAR: true, listsCandidates: true)
        XCTAssertNil(layout.first, "no big button")
        XCTAssertTrue(layout.showsReviewRow)
        XCTAssertTrue(layout.showsPlaceRow)
        XCTAssertTrue(layout.showsScanAgainRow)
        XCTAssertEqual(RoomFirstButtonRule.scanAgainTitle, "Scan Again")
        XCTAssertTrue(layout.showsCandidates)
        XCTAssertEqual(RoomScreenRules.rows(of: layout), [.reviewIn3D, .vents, .placeSamplersAndVents, .scanAgain])
    }

    func testAScannedRoomThatCannotBeFoundAgainHasReviewIn3DAsARow() {
        let layout = RoomFirstButtonRule.layout(isScanned: true, offersAnnotateInAR: false, listsCandidates: false)
        XCTAssertNil(layout.first)
        XCTAssertEqual(RoomFirstButtonRule.title(of: .reviewIn3D), "Review in 3D")
        XCTAssertTrue(layout.showsScanAgainRow)
        XCTAssertFalse(layout.showsCandidates)
        XCTAssertTrue(layout.showsReviewRow)
        XCTAssertEqual(RoomScreenRules.rows(of: layout), [.reviewIn3D, .scanAgain])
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
