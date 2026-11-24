import XCTest
@testable import IndoorAirMapperCore

/// Task 84: the people check reads RF-DETR's person class and holds a picture at 0.5 or more in any look.
final class PicturePersonRuleTests: XCTestCase {
    private func confidence(_ logits: [Float], queries: Int, classes: Int) -> Float {
        logits.withUnsafeBufferPointer { PicturePersonRule.bestPersonConfidence(logits: $0, queries: queries, classes: classes) }
    }

    func testTheNumbersWereFixedBeforeTheBuild() {
        XCTAssertEqual(PicturePersonRule.minimumConfidence, 0.5)
        XCTAssertEqual(PicturePersonRule.personClass, 1)
        XCTAssertEqual(PicturePersonRule.quarterTurns, [0, 1, 3])
    }

    func testItReadsThePersonClassOfEveryQuery() {
        // 3 queries, 4 classes: class 1 is person; a high logit of another class doesn't count.
        let logits: [Float] = [9, -5, 0, 0,   0, 2, 0, 0,   0, -1, 8, 0]
        XCTAssertEqual(confidence(logits, queries: 3, classes: 4), 1 / (1 + exp(-2)), accuracy: 1e-6)
    }

    func testNoPersonClassMeansNoPerson() {
        XCTAssertEqual(confidence([1, 2], queries: 2, classes: 1), 0)
        XCTAssertEqual(confidence([], queries: 0, classes: 91), 0)
        XCTAssertEqual(confidence([0, .nan, 0, .nan], queries: 2, classes: 2), 0)
    }

    func testAnyLookAtTheCutoffHoldsThePicture() {
        XCTAssertTrue(PicturePersonRule.showsPeople(bestConfidences: [0.1, 0.5, 0.2]))
        XCTAssertFalse(PicturePersonRule.showsPeople(bestConfidences: [0.49, 0.3, 0.0]))
        XCTAssertFalse(PicturePersonRule.showsPeople(bestConfidences: []))
    }
}
