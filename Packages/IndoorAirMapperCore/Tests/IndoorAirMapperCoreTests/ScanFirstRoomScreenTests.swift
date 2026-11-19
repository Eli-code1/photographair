import XCTest
@testable import IndoorAirMapperCore

/// Task b110, ruling 1. The owner, 2026-11-18: "have people scan a room first before they can do much else in the room
/// profile. I feel like that's the crux of having the room." Until a room has a scan, its screen shows its details and
/// one first step, Scan Room, with one line under it. The other tasks come once the room has a scan, and nothing anyone
/// recorded without one disappears.
final class ScanFirstRoomScreenTests: XCTestCase {
    func testARoomWithoutAScanShowsTheScanFirstLineAndNoCO2Row() {
        let tasks = RoomScreenRules.tasks(isScanned: false, hasCO2Readings: false, picturesWaiting: 0)
        XCTAssertTrue(tasks.showsScanFirstLine)
        XCTAssertFalse(tasks.showsCO2Row, "a CO2 reading comes after the scan")
        XCTAssertFalse(tasks.showsPictureCheck)
    }

    func testAScannedRoomShowsItsTasksAndNoScanFirstLine() {
        let tasks = RoomScreenRules.tasks(isScanned: true, hasCO2Readings: false, picturesWaiting: 0)
        XCTAssertFalse(tasks.showsScanFirstLine)
        XCTAssertTrue(tasks.showsCO2Row)
        XCTAssertFalse(tasks.showsPictureCheck, "no card without a picture that waits")
        XCTAssertTrue(RoomScreenRules.tasks(isScanned: true, hasCO2Readings: false, picturesWaiting: 3).showsPictureCheck)
    }

    func testCO2ReadingsWithoutAScanStillShow() {
        let tasks = RoomScreenRules.tasks(isScanned: false, hasCO2Readings: true, picturesWaiting: 0)
        XCTAssertTrue(tasks.showsCO2Row, "nothing anyone recorded disappears")
        XCTAssertTrue(tasks.showsScanFirstLine, "the scan is still the first step")
    }

    func testPicturesWithoutAScanStillShow() {
        let tasks = RoomScreenRules.tasks(isScanned: false, hasCO2Readings: false, picturesWaiting: 2)
        XCTAssertTrue(tasks.showsPictureCheck)
    }

    func testTheRoomWithoutAScanOffersOnlyScanRoom() {
        let layout = RoomFirstButtonRule.layout(isScanned: false, offersAnnotateInAR: true, listsCandidates: true)
        XCTAssertEqual(layout.first, .scanRoom)
        XCTAssertEqual(RoomScreenRules.rows(of: layout), [], "no Review in 3D, Possible Vents or placing before a scan")
    }

    func testTheLine() {
        XCTAssertEqual(RoomScreenText.scanFirstLine, "Scan the room first. Everything else builds on it.")
        XCTAssertTrue(AppMessage.roomScreenLines.texts.contains(RoomScreenText.scanFirstLine), "a message of the room screen")
        XCTAssertFalse(RoomScreenText.scanFirstLine.contains("\u{2014}"))
        XCTAssertFalse(RoomScreenText.scanFirstLine.lowercased().contains("please"))
    }

    func testTheDemoRoomHasAScan() {
        let room = DemoClassroom.make().room
        XCTAssertTrue(RoomFirstButtonRule.isScanned(scanStatus: room.scanStatus, hasRoomModel: false), "so its screen is unchanged")
    }
}
