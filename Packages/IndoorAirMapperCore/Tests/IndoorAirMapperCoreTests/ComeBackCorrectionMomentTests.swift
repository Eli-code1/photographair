import XCTest
@testable import IndoorAirMapperCore

/// Task 110: when the position check of a come back decides its correction (the moment the pose has settled, with the
/// samples of the settle), and which checks are a come back's.
final class ComeBackCorrectionMomentTests: XCTestCase {
    /// Task 118 (the alignment audit's M3): every check of a visit estimates and corrects, also after its first pass and
    /// in the scan's own session. Only the switch turns it off.
    func testEveryCheckCorrects() {
        XCTAssertTrue(ComeBackCorrection.correctsTheCheck(isEnabled: true))
        XCTAssertFalse(ComeBackCorrection.correctsTheCheck(isEnabled: false))
    }

    func testItDecidesTheMomentThePoseHasSettledWithTheSamplesOfTheSettle() {
        XCTAssertFalse(ComeBackCorrection.decidesNow(
            isComeBack: true, alreadyDecided: false, poseSettled: false, sampledWhileSettling: true, secondsOfTheCheck: 1.8
        ))
        XCTAssertTrue(ComeBackCorrection.decidesNow(
            isComeBack: true, alreadyDecided: false, poseSettled: true, sampledWhileSettling: true, secondsOfTheCheck: 0.5
        ))
    }

    func testAPoseSettledFromTheStartWaitsForTheChecksShortestTime() {
        XCTAssertFalse(ComeBackCorrection.decidesNow(
            isComeBack: true, alreadyDecided: false, poseSettled: true, sampledWhileSettling: false, secondsOfTheCheck: 1.0
        ))
        XCTAssertTrue(ComeBackCorrection.decidesNow(
            isComeBack: true, alreadyDecided: false, poseSettled: true, sampledWhileSettling: false,
            secondsOfTheCheck: FrameVerificationRules.minimumSeconds
        ))
    }

    func testOncePerCheckAndOnlyOnAComeBack() {
        XCTAssertFalse(ComeBackCorrection.decidesNow(
            isComeBack: true, alreadyDecided: true, poseSettled: true, sampledWhileSettling: true, secondsOfTheCheck: 3
        ))
        XCTAssertFalse(ComeBackCorrection.decidesNow(
            isComeBack: false, alreadyDecided: false, poseSettled: true, sampledWhileSettling: true, secondsOfTheCheck: 3
        ))
    }
}
