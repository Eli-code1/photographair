import XCTest
@testable import IndoorAirMapperCore

/// Task 64: why the shared session is run, and what its configuration may carry. Found in the
/// field (pull d, 2026-10-11): after a come back, every new scan ran the come back's
/// configuration again, with the saved map of the other room, and failed in "relocalizing".
final class SessionConfigurationIntentTests: XCTestCase {
    func testANewScanNeverCarriesAWorldMap() {
        let plan = SessionConfigurationRules.plan(for: .scan)
        XCTAssertEqual(plan.worldMap, .none)
        XCTAssertFalse(SessionConfigurationRules.carriesWorldMap(.scan, runningConfigurationHasMap: true), "the case of pull d")
        XCTAssertFalse(SessionConfigurationRules.carriesWorldMap(.scan, runningConfigurationHasMap: false))
    }

    func testANewScanStartsAFreshFrameFromTheRunningConfiguration() {
        let plan = SessionConfigurationRules.plan(for: .scan)
        XCTAssertTrue(plan.resetsTracking)
        XCTAssertTrue(plan.removesExistingAnchors)
        XCTAssertTrue(plan.continuesTheRunningConfiguration, "RoomPlan finds the session as it left it")
    }

    func testOnlyTheComeBackUsesTheSavedMap() {
        let plan = SessionConfigurationRules.plan(for: .comeBack)
        XCTAssertEqual(plan.worldMap, .theSavedMap)
        XCTAssertTrue(plan.resetsTracking)
        XCTAssertTrue(plan.removesExistingAnchors)
        XCTAssertFalse(plan.continuesTheRunningConfiguration)
        XCTAssertTrue(SessionConfigurationRules.carriesWorldMap(.comeBack, runningConfigurationHasMap: false))
        for intent in SessionConfigurationIntent.allCases where intent != .comeBack {
            XCTAssertNotEqual(SessionConfigurationRules.plan(for: intent).worldMap, .theSavedMap, "\(intent)")
        }
    }

    func testAnnotationKeepsTheFrameAndWhatTheSessionHas() {
        let plan = SessionConfigurationRules.plan(for: .annotate)
        XCTAssertEqual(plan.worldMap, .asTheSessionHasIt)
        XCTAssertFalse(plan.resetsTracking, "a reset would lose the frame of the scan")
        XCTAssertFalse(plan.removesExistingAnchors, "the marker must stay")
        XCTAssertTrue(plan.continuesTheRunningConfiguration)
        XCTAssertTrue(SessionConfigurationRules.carriesWorldMap(.annotate, runningConfigurationHasMap: true), "a visit that is still looking for its room")
        XCTAssertFalse(SessionConfigurationRules.carriesWorldMap(.annotate, runningConfigurationHasMap: false))
    }

    func testTheRecorderLineSaysWhetherAMapWasDropped() {
        XCTAssertEqual(
            SessionConfigurationRules.resetLine(intent: .scan, runningConfigurationHadMap: true),
            "session reset for a new scan intent=scan hadWorldMap=true runsWorldMap=false"
        )
        XCTAssertEqual(
            SessionConfigurationRules.resetLine(intent: .scan, runningConfigurationHadMap: false),
            "session reset for a new scan intent=scan hadWorldMap=false runsWorldMap=false"
        )
    }
}
