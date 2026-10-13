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

    func testAScannedRoomThatCanBeFoundShowsAnnotateInARFirstAndScanAgainAsARow() {
        let layout = RoomFirstButtonRule.layout(isScanned: true, offersAnnotateInAR: true, listsCandidates: true)
        XCTAssertEqual(layout.first, .annotateInAR)
        XCTAssertEqual(RoomFirstButtonRule.title(of: layout.first), "Place Samplers and Vents")
        XCTAssertTrue(layout.showsScanAgainRow)
        XCTAssertEqual(RoomFirstButtonRule.scanAgainTitle, "Scan Again")
        XCTAssertTrue(layout.showsCandidates)
        XCTAssertTrue(layout.showsReviewRow)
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
        XCTAssertEqual(RoomFirstButtonRule.projectRowAction(scanStatus: .complete), "View Room")
    }
}
