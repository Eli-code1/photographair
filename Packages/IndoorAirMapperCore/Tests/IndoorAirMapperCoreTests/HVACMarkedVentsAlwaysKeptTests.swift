import XCTest
@testable import IndoorAirMapperCore

/// Task 86 (Eli's build 96 test in Frog, 2026-11-24: "Bug with the vents not loading properly in the 3d view"): he
/// tapped a vent during the scan, the check after the scan said the walls did not line up (a cluttered room), and the
/// tapped vent waited unsaved for Continue Anyway, so Review in 3D showed nothing. His choice: "Always keep tapped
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
