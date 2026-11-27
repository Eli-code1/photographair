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

    private func decision(_ correction: FrameCorrection) -> ComeBackCorrection.Decision {
        ComeBackCorrection.decision(estimate: .correction(correction), isComeBack: true, isEnabled: true, correctionsSoFar: 0)
    }

    // MARK: - Should-fix 1, and task 118 (the alignment audit's M2): nothing is skipped because the check would pass

    func testACheckThatPassesWithARealOffsetIsStillCorrected() {
        // Apple's map found the room 8 cm off, and the ordinary rule lets that pass: the placed positions would carry it.
        let eightCentimeters = correction(meters: 0.08, degrees: 0.2)
        XCTAssertEqual(decision(eightCentimeters), .apply(eightCentimeters))
        let twoDegrees = correction(meters: 0.02, degrees: 2)
        XCTAssertEqual(decision(twoDegrees), .apply(twoDegrees))
        // Task 118: small ones too; with the evidence kept, a correction costs no wait.
        let small = correction(meters: 0.03, degrees: 0.5)
        XCTAssertEqual(decision(small), .apply(small))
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
