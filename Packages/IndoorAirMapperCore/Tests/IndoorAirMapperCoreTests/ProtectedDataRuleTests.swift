import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88 (code audit H15, APP-1): after a restart and before the first unlock, iOS may start the app's process; the
/// saved settings can't be read then and the iPad's own ID is nil. The app built everything at that moment: consent asked
/// again, defaults written over Pause Sync and an owed walk, and every file sent into a folder named "unknown-device".
final class ProtectedDataRuleTests: XCTestCase {
    func testTheAppIsBuiltOnlyOnceTheIPadsDataCanBeRead() {
        XCTAssertTrue(ProtectedDataRule.buildsTheApp(vendorIDKnown: true, protectedDataAvailable: true))
        XCTAssertTrue(ProtectedDataRule.buildsTheApp(vendorIDKnown: true, protectedDataAvailable: nil), "not known yet at launch: the ID tells")
        XCTAssertFalse(ProtectedDataRule.buildsTheApp(vendorIDKnown: false, protectedDataAvailable: nil), "before the first unlock")
        XCTAssertFalse(ProtectedDataRule.buildsTheApp(vendorIDKnown: true, protectedDataAvailable: false))
    }

    func testNothingIsSentUnderASharedName() {
        XCTAssertEqual(ProtectedDataRule.deviceID(vendorID: "ABC"), "ABC")
        XCTAssertNil(ProtectedDataRule.deviceID(vendorID: nil), "never a name every such iPad shares")
        XCTAssertFalse(ProtectedDataRule.sends(deviceID: nil))
        XCTAssertTrue(ProtectedDataRule.sends(deviceID: "ABC"))
    }
}
