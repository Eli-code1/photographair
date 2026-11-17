import XCTest
@testable import IndoorAirMapperCore

/// An iPad without a LiDAR scanner is told on the first screen that it cannot scan.
final class DeviceSupportNoticeTests: XCTestCase {
    func testAnIPadThatCanScanGetsNoNotice() {
        XCTAssertNil(DeviceSupportNotice.notice(scannerAvailable: true))
    }

    func testAnIPadWithoutTheScannerIsToldSoWithTheNameOfTheApp() throws {
        let notice = try XCTUnwrap(DeviceSupportNotice.notice(scannerAvailable: false))
        XCTAssertEqual(notice.headline, "This iPad can't scan rooms.")
        XCTAssertEqual(notice.firstLine, "PhotographAir needs an iPad or iPhone with a LiDAR scanner.")
        XCTAssertEqual(notice.models.count, 4)
        // App Review (2026-11-16): the app runs on iPhone too, so the list names the iPhone Pro models.
        XCTAssertTrue(notice.models.allSatisfy { $0.hasPrefix("iPad Pro") || $0.hasPrefix("iPhone 12 Pro") })
        XCTAssertTrue(notice.whatStillWorks.contains("look at rooms in 3D"))
    }

    func testTheTextsArePlain() throws {
        let notice = try XCTUnwrap(DeviceSupportNotice.notice(scannerAvailable: false))
        let texts = [notice.headline, notice.firstLine, notice.detailsTitle, notice.whatStillWorks] + notice.models
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("\u{2013}"), text)
            XCTAssertFalse(text.lowercased().contains("tracking"), text)
        }
    }
}
