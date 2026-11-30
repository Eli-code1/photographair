import XCTest
@testable import IndoorAirMapperCore

final class AnnotateToolbarPolicyTests: XCTestCase {
    private let ready = AnnotateToolbarState(
        isRoomActive: true,
        isPlacementAllowed: true,
        hasCameraFrame: true,
        isBusy: false,
        automaticHVACDetectionEnabled: true
    )

    func testEverythingIsEnabledWhenReady() {
        for tool in AnnotateTool.allCases {
            XCTAssertTrue(AnnotateToolbarPolicy.isEnabled(tool, state: ready), "\(tool)")
        }
        XCTAssertTrue(AnnotateToolbarPolicy.canPlace(state: ready))
    }

    func testPlacingNeedsPlacementAllowed() {
        var state = ready
        state.isPlacementAllowed = false
        XCTAssertFalse(AnnotateToolbarPolicy.canPlace(state: state))
        // Choosing a tool stays possible, so the hint and the tracking message are visible.
        XCTAssertTrue(AnnotateToolbarPolicy.isEnabled(.sampler, state: state))
    }

    func testNothingWorksForARoomWhoseFrameTheSessionDoesNotHold() {
        var state = ready
        state.isRoomActive = false
        XCTAssertFalse(AnnotateToolbarPolicy.canPlace(state: state))
        for tool in AnnotateTool.allCases where tool != .hvacCandidates {
            XCTAssertFalse(AnnotateToolbarPolicy.isEnabled(tool, state: state), "\(tool)")
        }
    }

    func testBusyBlocksToolsAndPlacing() {
        var state = ready
        state.isBusy = true
        XCTAssertFalse(AnnotateToolbarPolicy.canPlace(state: state))
        for tool in AnnotateTool.allCases {
            XCTAssertFalse(AnnotateToolbarPolicy.isEnabled(tool, state: state), "\(tool)")
        }
    }

    func testPhotoNeedsACameraFrameButNotPlacement() {
        var state = ready
        state.isPlacementAllowed = false
        XCTAssertTrue(AnnotateToolbarPolicy.isEnabled(.photo, state: state))
        state.hasCameraFrame = false
        XCTAssertFalse(AnnotateToolbarPolicy.isEnabled(.photo, state: state))
    }

    /// Confirming a candidate stores a vent position, so the tool follows the placing tools.
    func testHVACCandidatesAreOffWhileTheFrameIsNotVerified() {
        var state = ready
        state.isFrameVerified = false
        XCTAssertFalse(AnnotateToolbarPolicy.isEnabled(.hvacCandidates, state: state))
    }

    func testHVACCandidatesFollowsTheFeatureFlag() {
        var state = ready
        state.automaticHVACDetectionEnabled = false
        XCTAssertFalse(AnnotateToolbarPolicy.isEnabled(.hvacCandidates, state: state))
    }

    func testCameraPoseIsRecordedOnlyWhileTheFrameOfTheScanIsVerified() {
        XCTAssertTrue(AnnotateToolbarPolicy.recordsCameraPose(state: ready))
        var state = ready
        state.isFrameVerified = false
        XCTAssertFalse(AnnotateToolbarPolicy.recordsCameraPose(state: state))
        state = ready
        state.isPlacementAllowed = false
        XCTAssertTrue(AnnotateToolbarPolicy.recordsCameraPose(state: state), "an alignment lock does not make the camera pose wrong")
        state = ready
        state.isRoomActive = false
        XCTAssertFalse(AnnotateToolbarPolicy.recordsCameraPose(state: state))
    }

    func testRotationStepIsFifteenDegrees() {
        XCTAssertEqual(AnnotateConstants.rotationStepDegrees, 15)
        XCTAssertEqual(AnnotateConstants.rotationStepRadians, 15 * .pi / 180, accuracy: 1e-6)
    }

    func testPhotoCategoriesAreListedInSpecOrderWithDisplayNames() {
        XCTAssertEqual(PhotoCategoryChoices.all, [.roomOverview, .sampler, .hvac, .doorway, .window, .other])
        XCTAssertEqual(PhotoCategoryChoices.all.map(PhotoCategoryChoices.displayName), ["Room overview", "Sampler", "Vent", "Doorway", "Window", "Other"])
        XCTAssertEqual(Set(PhotoCategoryChoices.all), Set(PhotoCategory.allCases))
    }

    func testLiveLabelScaleIsMildAndShrinksOnlyUpClose() {
        let fov: Float = 60 * .pi / 180
        // Across a room a label keeps at least its design size.
        XCTAssertEqual(LiveMarkerLabelScale.scale(distanceMeters: 3.5, viewportHeightPoints: 1000, verticalFOVRadians: fov), 1)
        // Task 147: the owner's video, a sampler's name half a meter away filled the screen (9 cm letters, about 156
        // points tall). Up close a label is never taller on screen than `largestTextPoints`.
        let close = LiveMarkerLabelScale.scale(distanceMeters: 0.5, viewportHeightPoints: 1000, verticalFOVRadians: fov)
        let metersPerPoint = 2 * 0.5 * tan(fov / 2) / 1000
        XCTAssertEqual(close * ReviewMarkerScale.designTextHeightMeters / metersPerPoint, LiveMarkerLabelScale.largestTextPoints, accuracy: 0.01)
        XCTAssertLessThan(close, 0.25)
        XCTAssertGreaterThan(LiveMarkerLabelScale.scale(distanceMeters: 0.01, viewportHeightPoints: 1000, verticalFOVRadians: fov), 0)
        let far = LiveMarkerLabelScale.scale(distanceMeters: 50, viewportHeightPoints: 1000, verticalFOVRadians: fov)
        XCTAssertEqual(far, LiveMarkerLabelScale.range.upperBound)
        let mid = LiveMarkerLabelScale.scale(distanceMeters: 8, viewportHeightPoints: 1000, verticalFOVRadians: fov)
        XCTAssertEqual(mid, ReviewMarkerScale.scale(distanceMeters: 8, viewportHeightPoints: 1000, verticalFOVRadians: fov), accuracy: 1e-5)
    }
}
