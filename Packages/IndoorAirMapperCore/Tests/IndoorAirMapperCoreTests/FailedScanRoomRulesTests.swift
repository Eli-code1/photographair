import XCTest
@testable import IndoorAirMapperCore

/// Task 64: a scan that fails before any room data leaves the room as it was. Found in the field
/// (pull d, 2026-10-11): two failed scans after "Scan as New Room" left the empty rooms
/// "Test (rescan)" and "Test (rescan 2)".
final class FailedScanRoomRulesTests: XCTestCase {
    func testACaptureHasRoomDataOnceTrackingWasNormal() {
        XCTAssertFalse(ScanRules.captureHasRoomData(trackingHasBeenNormal: false, captureIsSimulated: false), "pull d: relocalizing all the time")
        XCTAssertTrue(ScanRules.captureHasRoomData(trackingHasBeenNormal: true, captureIsSimulated: false))
    }

    func testASimulatedCaptureHasRoomDataFromItsStart() {
        // The simulator has no camera, so tracking is never normal there.
        XCTAssertTrue(ScanRules.captureHasRoomData(trackingHasBeenNormal: false, captureIsSimulated: true))
    }

    func testANewRoomOfAScanThatFailedBeforeAnyRoomDataIsRemovedAgain() {
        XCTAssertEqual(ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: true, captureHadRoomData: false), .removeTheNewRoom)
    }

    func testANewRoomWithRoomDataStaysAsNotScanned() {
        // Dataset pictures and candidates of the attempt are in its folder.
        XCTAssertEqual(ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: true, captureHadRoomData: true), .keepNotScanned)
    }

    func testAnExistingRoomKeepsItsPreviousScanWhenTheCaptureHadNoRoomData() {
        XCTAssertEqual(ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: false, captureHadRoomData: false), .keepAsItWas)
    }

    func testAnExistingRoomIsNotScannedOnceRoomDataReplacedThePreviousScan() {
        XCTAssertEqual(ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: false, captureHadRoomData: true), .keepNotScanned)
    }

    func testThePreviousScanGoesOnlyWithRoomDataOrAResult() {
        XCTAssertFalse(ScanRules.removesPreviousScan(captureHasRoomData: false, captureDeliveredAResult: false))
        XCTAssertTrue(ScanRules.removesPreviousScan(captureHasRoomData: true, captureDeliveredAResult: false))
        XCTAssertTrue(ScanRules.removesPreviousScan(captureHasRoomData: false, captureDeliveredAResult: true), "a result is room data")
    }
}
