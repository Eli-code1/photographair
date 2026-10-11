import XCTest
@testable import IndoorAirMapperCore

/// Review A, M1: the recorder keeps hearing the shared session. RoomPlan may take the delegate
/// for a scan; the recorder then wraps it and passes every call on, and takes the place again
/// when that delegate is gone.
final class SessionListeningTests: XCTestCase {
    func testAnEmptyPlaceIsTaken() {
        XCTAssertEqual(SessionListening.action(for: .none), .becomeDelegate)
    }

    func testTheRecorderOrItsLiveWrapperIsLeftAlone() {
        XCTAssertEqual(SessionListening.action(for: .recorder), .keep)
        XCTAssertEqual(SessionListening.action(for: .wrapperOfLiveDelegate), .keep)
    }

    func testAnotherDelegateIsWrappedNotReplaced() {
        XCTAssertEqual(SessionListening.action(for: .other), .wrap, "RoomPlan keeps every call it gets")
    }

    func testAWrapperWhoseDelegateIsGoneGivesThePlaceBack() {
        XCTAssertEqual(SessionListening.action(for: .wrapperOfGoneDelegate), .becomeDelegate)
    }
}
