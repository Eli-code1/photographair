import XCTest
@testable import IndoorAirMapperCore

/// What the annotation screen shows while the iPad's position in the room is being checked.
final class AnnotateFramePresentationTests: XCTestCase {
    private func state(verified: Bool, verifying: Bool = false, tryAgain: Bool = false, gaveUp: Bool = false) -> AnnotateFrameState {
        AnnotateFrameState(isFrameVerified: verified, isVerifyingFrame: verifying, offersTryAgain: tryAgain, hasGivenUp: gaveUp)
    }

    func testVerifiedFrameShowsMarkersAndNoFrameControls() {
        let presentation = AnnotateFramePresentation(state(verified: true))
        XCTAssertTrue(presentation.showsMarkers)
        XCTAssertFalse(presentation.showsProgress)
        XCTAssertFalse(presentation.showsTryAgain)
        XCTAssertFalse(presentation.showsOpenReview)
    }

    func testUnverifiedFrameHidesEveryMarker() {
        for verifying in [false, true] {
            XCTAssertFalse(AnnotateFramePresentation(state(verified: false, verifying: verifying)).showsMarkers)
        }
    }

    func testProgressWhileVerifyingAndTryAgainWhenOffered() {
        XCTAssertTrue(AnnotateFramePresentation(state(verified: false, verifying: true)).showsProgress)
        let offered = AnnotateFramePresentation(state(verified: false, tryAgain: true))
        XCTAssertTrue(offered.showsTryAgain)
        XCTAssertFalse(offered.showsOpenReview)
        // No Try Again while an attempt is already running.
        XCTAssertFalse(AnnotateFramePresentation(state(verified: false, verifying: true, tryAgain: true)).showsTryAgain)
    }

    func testGivingUpOffersOnlyTheReview() {
        let gaveUp = AnnotateFramePresentation(state(verified: false, tryAgain: true, gaveUp: true))
        XCTAssertTrue(gaveUp.showsOpenReview)
        XCTAssertFalse(gaveUp.showsTryAgain)
        XCTAssertFalse(gaveUp.showsMarkers)
        XCTAssertEqual(AnnotateFramePresentation.openReviewTitle, "Open Review in 3D")
        XCTAssertEqual(AnnotateFramePresentation.useReviewNote, "Use Review in 3D to add or move things.")
    }

    func testCameraPoseAndPlacingFollowTheVerifiedFrame() {
        var toolbar = AnnotateToolbarState(isRoomActive: true, isPlacementAllowed: true, hasCameraFrame: true, isBusy: false, automaticHVACDetectionEnabled: true)
        toolbar.isFrameVerified = false
        XCTAssertFalse(AnnotateToolbarPolicy.recordsCameraPose(state: toolbar))
        XCTAssertFalse(AnnotateToolbarPolicy.canPlace(state: toolbar))
        for tool in [AnnotateTool.sampler, .hvac, .measure] {
            XCTAssertFalse(AnnotateToolbarPolicy.isEnabled(tool, state: toolbar), "\(tool)")
        }
        toolbar.isFrameVerified = true
        XCTAssertTrue(AnnotateToolbarPolicy.recordsCameraPose(state: toolbar))
        XCTAssertTrue(AnnotateToolbarPolicy.canPlace(state: toolbar))
    }

    /// Audit H9: the iPad losing its place clears a tapped marker, but not the one whose Edit sheet is open: the
    /// sheet is drawn from it, and typed fields need no confirmed position.
    func testALostPositionKeepsTheMarkerWhoseEditSheetIsOpen() {
        XCTAssertTrue(AnnotateSelectionRule.keepsSelection(isFrameVerified: false, editSheetIsOpen: true))
        XCTAssertFalse(AnnotateSelectionRule.keepsSelection(isFrameVerified: false, editSheetIsOpen: false))
        XCTAssertTrue(AnnotateSelectionRule.keepsSelection(isFrameVerified: true, editSheetIsOpen: false))
        XCTAssertTrue(AnnotateSelectionRule.keepsSelection(isFrameVerified: true, editSheetIsOpen: true))
    }
}
