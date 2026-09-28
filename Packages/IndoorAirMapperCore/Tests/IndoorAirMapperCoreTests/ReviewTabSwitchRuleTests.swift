import XCTest
@testable import IndoorAirMapperCore

/// Switching tabs in the review finishes what is open, like tapping Done. Nothing is ever saved by
/// a tab switch.
final class ReviewTabSwitchRuleTests: XCTestCase {
    private let sampler = UUID()

    func testLookingAtASamplerThenFlippingTabsIsLikeDone() {
        let before = ReviewPanelState(tab: .samplers, selectedAnnotationID: sampler, placement: .none)
        XCTAssertEqual(ReviewTabSwitchRule.state(afterTapping: .hvac, from: before), ReviewPanelState(tab: .hvac, selectedAnnotationID: nil, placement: .none))
    }

    func testEveryOtherTabClearsTheSelection() {
        for tab in ReviewTab.allCases where tab != .room {
            let after = ReviewTabSwitchRule.state(afterTapping: tab, from: ReviewPanelState(tab: .room, selectedAnnotationID: sampler, placement: .none))
            XCTAssertEqual(after.tab, tab)
            XCTAssertNil(after.selectedAnnotationID, tab.rawValue)
        }
    }

    func testAnUnconfirmedGhostIsCancelledWithoutSaving() {
        let after = ReviewTabSwitchRule.state(afterTapping: .airflow, from: ReviewPanelState(tab: .room, selectedAnnotationID: nil, placement: .placingNew))
        XCTAssertEqual(after, ReviewPanelState(tab: .airflow, selectedAnnotationID: nil, placement: .none))
    }

    func testAMoveInProgressIsCancelledAndTheSelectionCleared() {
        let after = ReviewTabSwitchRule.state(afterTapping: .room, from: ReviewPanelState(tab: .samplers, selectedAnnotationID: sampler, placement: .moving))
        XCTAssertEqual(after, ReviewPanelState(tab: .room, selectedAnnotationID: nil, placement: .none))
    }

    func testTappingTheTabThatIsAlreadyOpenChangesNothing() {
        let before = ReviewPanelState(tab: .samplers, selectedAnnotationID: sampler, placement: .moving)
        XCTAssertEqual(ReviewTabSwitchRule.state(afterTapping: .samplers, from: before), before)
    }
}
