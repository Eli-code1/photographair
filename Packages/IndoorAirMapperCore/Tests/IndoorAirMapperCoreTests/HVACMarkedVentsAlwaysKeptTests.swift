import XCTest
@testable import IndoorAirMapperCore

/// Task 86 (the owner's build 96 test in room A, 2026-11-24: "Bug with the vents not loading properly in the 3d view"): they
/// tapped a vent during the scan, the check after the scan said the walls did not line up (a cluttered room), and the
/// tapped vent waited unsaved for Continue Anyway, so Review in 3D showed nothing. Their choice: "Always keep tapped
/// vents". A vent tapped during the scan is saved while placing waits; every other candidate still waits.
final class HVACMarkedVentsAlwaysKeptTests: XCTestCase {
    func testATappedVentIsSavedWhilePlacingWaits() {
        XCTAssertTrue(HVACScanMarks.maySave(isMarkedDuringScan: true, placingAllowed: false))
        XCTAssertTrue(HVACScanMarks.maySave(isMarkedDuringScan: true, placingAllowed: true))
    }

    func testAnyOtherCandidateStillWaitsForPlacing() {
        XCTAssertFalse(HVACScanMarks.maySave(isMarkedDuringScan: false, placingAllowed: false))
        XCTAssertTrue(HVACScanMarks.maySave(isMarkedDuringScan: false, placingAllowed: true))
    }
}
