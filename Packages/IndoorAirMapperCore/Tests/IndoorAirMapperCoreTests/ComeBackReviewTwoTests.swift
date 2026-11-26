import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 110, the second review of the app side: accuracy of the placed positions wins over speed, a check passes only
/// once its shortest time is up, and Find the Room's map read leaves no way to start the corners under it.
final class ComeBackReviewTwoTests: XCTestCase {
    private func correction(meters: Float, degrees: Float) -> FrameCorrection {
        var transform = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0)))
        transform.columns.3 = SIMD4(meters, 0, 0, 1)
        return FrameCorrection(
            transform: transform, yawDegrees: degrees, shift: SIMD3(meters, 0, 0),
            matchedWallSamples: 300, residualMeters: 0.01, shareWithinResidualLimit: 0.9
        )
    }

    private func decision(_ correction: FrameCorrection, passes: Bool) -> ComeBackCorrection.Decision {
        ComeBackCorrection.decision(
            estimate: .correction(correction), isComeBack: true, isEnabled: true, correctionsSoFar: 0, checkPassesWithoutIt: passes
        )
    }

    // MARK: - Should-fix 1: only a small correction is skipped when the check passes without it

    func testACheckThatPassesWithARealOffsetIsStillCorrected() {
        // Apple's map found the room 8 cm off, and the ordinary rule lets that pass: the placed positions would carry it.
        let eightCentimeters = correction(meters: 0.08, degrees: 0.2)
        XCTAssertEqual(decision(eightCentimeters, passes: true), .apply(eightCentimeters))
        let twoDegrees = correction(meters: 0.02, degrees: 2)
        XCTAssertEqual(decision(twoDegrees, passes: true), .apply(twoDegrees))
    }

    func testOnlyASmallCorrectionIsSkippedWhenTheCheckPassesWithoutIt() {
        XCTAssertEqual(ComeBackCorrection.smallestWorthAWaitMeters, 0.05)
        XCTAssertEqual(ComeBackCorrection.smallestWorthAWaitDegrees, 1)
        let atTheLimit = correction(meters: 0.05, degrees: 1)
        XCTAssertEqual(decision(atTheLimit, passes: true), .none(.passesWithoutIt, detail: ComeBackCorrection.sizeText(atTheLimit)))
        XCTAssertEqual(decision(atTheLimit, passes: false), .apply(atTheLimit), "a check that wouldn't pass gets the correction")
        let justOver = correction(meters: 0.051, degrees: 0)
        XCTAssertEqual(decision(justOver, passes: true), .apply(justOver))
        let turnedLeft = correction(meters: 0.01, degrees: -1.2)
        XCTAssertEqual(decision(turnedLeft, passes: true), .apply(turnedLeft))
    }

    // MARK: - Minor 3: "would pass" only once the check's shortest time is up

    func testACheckPassesWithoutTheCorrectionOnlyAfterItsShortestTime() {
        let aligned = ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 380, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned,
            floorSampleCount: 200, floorOffsetMeters: 0.004, wallDirectionCount: 3
        )
        XCTAssertFalse(ComeBackCorrection.checkPassesNow(aligned, secondsOfTheCheck: FrameVerificationRules.minimumSeconds - 0.1))
        XCTAssertTrue(ComeBackCorrection.checkPassesNow(aligned, secondsOfTheCheck: FrameVerificationRules.minimumSeconds))
        let wrong = ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 20, ignoredSampleCount: 0, medianDistanceMeters: 0.2, verdict: .suspect,
            reason: .wallsDoNotMatch, wallDirectionCount: 3
        )
        XCTAssertFalse(ComeBackCorrection.checkPassesNow(wrong, secondsOfTheCheck: 5))
    }

    // MARK: - Minor 2: no corners while Find the Room reads the map

    func testTheCornersAreNotOfferedWhileTheMapIsRead() {
        XCTAssertTrue(CornerLineUpTexts.isOffered(secondsSinceStart: 40, roomFound: false, mapIsBeingRead: false))
        XCTAssertFalse(CornerLineUpTexts.isOffered(secondsSinceStart: 40, roomFound: false, mapIsBeingRead: true),
                       "a tap now would start the corners' run under the map's")
        XCTAssertFalse(CornerLineUpTexts.mayStartTheCorners(mapIsBeingRead: true))
        XCTAssertTrue(CornerLineUpTexts.mayStartTheCorners(mapIsBeingRead: false))
    }
}
