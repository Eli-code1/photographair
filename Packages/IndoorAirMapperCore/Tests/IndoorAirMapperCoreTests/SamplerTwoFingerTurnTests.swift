import XCTest
@testable import IndoorAirMapperCore

/// Task 55, review B C1: a pinch or a two-finger pan always turns the fingers a little. A turn is
/// taken only when the fingers turned past 8 degrees while the pinch stayed within 10 percent and
/// the pan under 20 points; otherwise the gesture is a zoom or a pan and nothing is saved.
final class SamplerTwoFingerTurnTests: XCTestCase {
    private let degree: Float = .pi / 180

    func testTheLimitsAreTheChosenOnes() {
        XCTAssertEqual(SamplerTwoFingerTurnRule.thresholdRadians, 8 * degree, accuracy: 1e-6)
        XCTAssertEqual(SamplerTwoFingerTurnRule.maximumScaleChange, 0.10, accuracy: 1e-6)
        XCTAssertEqual(SamplerTwoFingerTurnRule.maximumPanPoints, 20, accuracy: 1e-6)
    }

    func testAClearTurnWithStillFingersIsATurn() {
        XCTAssertTrue(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: 20 * degree, scale: 1.02, panPoints: 5))
        XCTAssertTrue(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: -9 * degree, scale: 0.95, panPoints: 0))
    }

    func testASmallTurnIsNoTurn() {
        XCTAssertFalse(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: 5 * degree, scale: 1, panPoints: 0))
        XCTAssertFalse(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: -7.9 * degree, scale: 1, panPoints: 0))
    }

    func testAPinchOrAPanWithATurnIsNoTurn() {
        XCTAssertFalse(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: 20 * degree, scale: 1.2, panPoints: 0))
        XCTAssertFalse(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: 20 * degree, scale: 0.85, panPoints: 0))
        XCTAssertFalse(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: 20 * degree, scale: 1, panPoints: 25))
        XCTAssertFalse(SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: .nan, scale: 1, panPoints: 0))
    }

    func testAPinchThatTurnsLaterStaysAPinch() {
        var gesture = SamplerTwoFingerTurn()
        XCTAssertFalse(gesture.update(rotationRadians: 3 * degree, scale: 1.3, panPoints: 0))
        // The scale comes back and the fingers turn on: the gesture was a zoom and stays one.
        XCTAssertFalse(gesture.update(rotationRadians: 15 * degree, scale: 1.0, panPoints: 0))
        XCTAssertFalse(gesture.isApplied)
    }

    func testATurnOnceTakenStaysATurn() {
        var gesture = SamplerTwoFingerTurn()
        XCTAssertFalse(gesture.update(rotationRadians: 4 * degree, scale: 1.01, panPoints: 2))
        XCTAssertTrue(gesture.update(rotationRadians: 10 * degree, scale: 1.03, panPoints: 4))
        // The hand that turns may then drift a little: the sampler keeps following it.
        XCTAssertTrue(gesture.update(rotationRadians: 30 * degree, scale: 1.2, panPoints: 30))
        XCTAssertTrue(gesture.isApplied)
    }

    /// The live AR view: its only recognizer is the turn, and the decision is the same one, read
    /// from the two fingers' own spread and middle.
    func testTheLiveViewUsesTheSameRule() {
        var pinchWithATurn = SamplerTwoFingerTurn()
        _ = pinchWithATurn.update(rotationRadians: 6 * degree, scale: 1.6, panPoints: 3)
        XCTAssertFalse(pinchWithATurn.isApplied, "a pinch of the live view turns nothing")
        var turn = SamplerTwoFingerTurn()
        _ = turn.update(rotationRadians: 45 * degree, scale: 1.04, panPoints: 8)
        XCTAssertTrue(turn.isApplied)
    }
}
