import Foundation
import XCTest
@testable import IndoorAirMapperCore

/// Task 88, the code audit of 2026-11-24 (Medium findings under "Sync, pictures and privacy").
final class SyncAuditHoldsTests: XCTestCase {
    private func conditions(onWiFi: Bool = true, onCellular: Bool = false, cellularAllowed: Bool = false, expensive: Bool = false) -> SyncConditions {
        var conditions = SyncConditions(hasKey: true, consented: true, paused: false, onWiFi: onWiFi, onCellular: onCellular, cellularAllowed: cellularAllowed,
                                        lowDataMode: false, batteryFraction: 0.9, onPower: false)
        conditions.expensive = expensive
        return conditions
    }

    // MARK: SYNC-5, APP-2: a Debug build with the real key and a test store

    func testOnlyTheLiveStoreTheUITestStubOrTheLabCheckUseTheKey() {
        XCTAssertTrue(SyncDebugRule.usesTheKey(liveStore: true, uiTestStub: false, labCheck: false))
        XCTAssertTrue(SyncDebugRule.usesTheKey(liveStore: false, uiTestStub: true, labCheck: false), "the stub answers everything itself")
        XCTAssertTrue(SyncDebugRule.usesTheKey(liveStore: false, uiTestStub: false, labCheck: true), "the check against the lab, on purpose")
        XCTAssertFalse(SyncDebugRule.usesTheKey(liveStore: false, uiTestStub: false, labCheck: false),
                       "a test store, an imported folder or the iPad drive never reaches the real lab")
    }

    func testTheDemoGoesOnlyToTheLabCheckAndTheUITestStub() {
        XCTAssertTrue(SyncDebugRule.sendsTheDemo(labCheck: true, uiTestStub: false))
        XCTAssertTrue(SyncDebugRule.sendsTheDemo(labCheck: false, uiTestStub: true), "nothing reaches the network")
        XCTAssertFalse(SyncDebugRule.sendsTheDemo(labCheck: false, uiTestStub: false))
    }

    // MARK: SYNC-6: a run under way while a camera screen shows

    func testACameraScreenHoldsTheRunBeforeTheNextFile() {
        XCTAssertEqual(SyncPolicy.holdDuringARun(conditions(), cameraRuns: true), .cameraScreen)
        XCTAssertNil(SyncPolicy.holdDuringARun(conditions(), cameraRuns: false))
        XCTAssertEqual(SyncPolicy.holdDuringARun(conditions(onWiFi: false), cameraRuns: false), .noConnection, "the other holds as before")
        XCTAssertNotEqual(SyncText.statusLine(.held(.cameraScreen, filesLeft: 3)), "")
    }

    // MARK: SYNC-7: a phone's hotspot

    func testAPhonesHotspotCountsAsCellular() {
        XCTAssertEqual(SyncPolicy.hold(conditions(expensive: true)), .wiFiOnly, "a 0.6 GB room over a phone's plan is a surprise bill")
        XCTAssertNil(SyncPolicy.hold(conditions(cellularAllowed: true, expensive: true)), "Use Cellular on lets it go")
        XCTAssertNil(SyncPolicy.hold(conditions()))
        XCTAssertFalse(SyncPolicy.allowsExpensiveNetworkAccess(cellularAllowed: false))
        XCTAssertTrue(SyncPolicy.allowsExpensiveNetworkAccess(cellularAllowed: true))
    }
}
