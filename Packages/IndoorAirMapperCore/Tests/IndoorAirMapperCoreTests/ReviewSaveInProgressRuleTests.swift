import XCTest
@testable import IndoorAirMapperCore

/// Once Save was tapped, the write is one step: Cancel and the tabs are off until it has ended.
/// Before Save, a tab switch or Cancel saves nothing. An open suggestion panel closes on a tab
/// switch whether or not a placement is open.
final class ReviewSaveInProgressRuleTests: XCTestCase {
    private let id = UUID()

    func testATabSwitchWhileSavingChangesNothing() {
        let saving = ReviewPanelState(tab: .samplers, selectedAnnotationID: id, placement: .saving)
        XCTAssertFalse(ReviewTabSwitchRule.allowsTabSwitch(saving))
        XCTAssertEqual(ReviewTabSwitchRule.state(afterTapping: .room, from: saving), saving)
    }

    func testCancelIsOffOnlyWhileSaving() {
        XCTAssertFalse(ReviewTabSwitchRule.allowsCancel(.saving))
        for activity in [ReviewPlacementActivity.none, .placingNew, .moving] {
            XCTAssertTrue(ReviewTabSwitchRule.allowsCancel(activity))
        }
    }

    func testBeforeSaveATabSwitchStillCancels() {
        let moving = ReviewPanelState(tab: .samplers, selectedAnnotationID: id, placement: .moving)
        XCTAssertTrue(ReviewTabSwitchRule.allowsTabSwitch(moving))
        XCTAssertEqual(ReviewTabSwitchRule.state(afterTapping: .room, from: moving).placement, .none)
    }

    func testATabSwitchClosesTheSuggestionsWithoutAPlacement() {
        let open = ReviewPanelState(tab: .samplers, selectedAnnotationID: nil, placement: .none, suggestionsOpen: true)
        XCTAssertFalse(ReviewTabSwitchRule.state(afterTapping: .room, from: open).suggestionsOpen)
        XCTAssertTrue(ReviewTabSwitchRule.state(afterTapping: .samplers, from: open).suggestionsOpen, "Tapping the open tab changes nothing")
    }
}
