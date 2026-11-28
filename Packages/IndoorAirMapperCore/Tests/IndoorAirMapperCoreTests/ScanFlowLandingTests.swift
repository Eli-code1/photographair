import XCTest
@testable import IndoorAirMapperCore

/// Task 139 (store recheck, pass 14): after Scan as New Room, closing the scan landed on the room it was started from,
/// so the new scan could look lost. The room screen now shows the room the scan went into, unless that room was made for
/// a scan that captured nothing and was removed again.
final class ScanFlowLandingTests: XCTestCase {
    private let old = UUID()
    private let new = UUID()

    func testAnOrdinaryScanStaysOnItsRoom() {
        XCTAssertEqual(ScanFlowLanding.roomToShow(openedFor: old, scanned: old, newRoomWasRemoved: false), old)
    }

    func testScanAsNewRoomLandsOnTheNewRoom() {
        XCTAssertEqual(ScanFlowLanding.roomToShow(openedFor: old, scanned: new, newRoomWasRemoved: false), new)
    }

    func testANewRoomRemovedAgainLandsOnTheRoomItWasStartedFrom() {
        XCTAssertEqual(ScanFlowLanding.roomToShow(openedFor: old, scanned: new, newRoomWasRemoved: true), old)
    }

    func testTheRoomOfAScanThatSavedNothingButHadRoomDataStays() {
        // `keepNotScanned`: the new room is kept (not scanned), so the screen shows it.
        let outcome = ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: true, captureHadRoomData: true)
        XCTAssertEqual(ScanFlowLanding.roomToShow(openedFor: old, scanned: new, unsavedScanOutcome: outcome), new)
        let removed = ScanRules.roomAfterUnsavedScan(roomWasCreatedForThisScan: true, captureHadRoomData: false)
        XCTAssertEqual(ScanFlowLanding.roomToShow(openedFor: old, scanned: new, unsavedScanOutcome: removed), old)
        XCTAssertEqual(ScanFlowLanding.roomToShow(openedFor: old, scanned: new, unsavedScanOutcome: nil), new, "a scan that saved")
    }

    /// The room screen swaps the room it shows for the one the scan landed on, in place, so Back still leads to the
    /// project. Only the last room screen of the path is swapped; nothing changes when the scan stayed on its room or the
    /// path has no screen of it (the project screen opens the room a scan went into by itself).
    func testThePathSwapsTheRoomScreenInPlace() {
        let project = UUID()
        let path: [ScanFlowLanding.Step] = [.project(project), .room(project, old)]
        XCTAssertEqual(ScanFlowLanding.path(path, landingOn: new, from: old), [.project(project), .room(project, new)])
        XCTAssertEqual(ScanFlowLanding.path(path, landingOn: old, from: old), path)
        let deeper: [ScanFlowLanding.Step] = [.project(project), .room(project, old), .other]
        XCTAssertEqual(ScanFlowLanding.path(deeper, landingOn: new, from: old), [.project(project), .room(project, new), .other])
        XCTAssertEqual(ScanFlowLanding.path([.project(project)], landingOn: new, from: old), [.project(project)], "no screen of the room")
    }
}
