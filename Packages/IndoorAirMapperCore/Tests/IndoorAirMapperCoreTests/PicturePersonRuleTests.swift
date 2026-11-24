import XCTest
@testable import IndoorAirMapperCore

/// Task 84: the people check reads RF-DETR's person class and holds a picture at 0.5 or more in any look.
final class PicturePersonRuleTests: XCTestCase {
    func testTheNumbersWereFixedBeforeTheBuild() {
        XCTAssertEqual(PicturePersonRule.minimumConfidence, 0.5)
        XCTAssertEqual(PicturePersonRule.personClass, 1)
        XCTAssertEqual(PicturePersonRule.quarterTurns, [0, 1, 3, 2], "upside down is looked at too")
    }

    func testTheBestPersonLogitDecides() {
        XCTAssertEqual(PicturePersonRule.bestPersonConfidence(personLogits: [-5, 2, -1]) ?? -1, 1 / (1 + exp(-2)), accuracy: 1e-6)
    }

    func testAnAnswerThatCantBeTrustedIsNoAnswerNeverNoPeople() {
        XCTAssertNil(PicturePersonRule.bestPersonConfidence(personLogits: []))
        XCTAssertNil(PicturePersonRule.bestPersonConfidence(personLogits: [0, .nan, -3]), "one bad number spoils the answer")
        XCTAssertNil(PicturePersonRule.bestPersonConfidence(personLogits: [.infinity]))
    }

    func testAnyLookAtTheCutoffHoldsThePicture() {
        XCTAssertTrue(PicturePersonRule.showsPeople(bestConfidences: [0.1, 0.5, 0.2]))
        XCTAssertFalse(PicturePersonRule.showsPeople(bestConfidences: [0.49, 0.3, 0.0]))
        XCTAssertFalse(PicturePersonRule.showsPeople(bestConfidences: []))
    }
}
