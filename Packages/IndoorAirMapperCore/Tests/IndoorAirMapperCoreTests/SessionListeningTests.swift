import XCTest
@testable import IndoorAirMapperCore

/// Review A, M1: the recorder keeps hearing the shared session. RoomPlan may take the delegate
/// for a scan; outside a capture the recorder then wraps it and passes every call on, and takes the
/// place again when that delegate is gone. During a capture it stays out.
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

    // Field, build 107 on iPadOS 27.2.1: RoomPlan never started, with the recorder in the session's delegate place.
    // While RoomPlan captures, the session's delegate place is RoomPlan's alone, as in Apple's own setup.

    func testWhileRoomPlanCapturesTheRecorderLeavesThePlace() {
        XCTAssertEqual(SessionListening.action(for: .recorder, roomPlanCaptures: true), .leave)
        XCTAssertEqual(SessionListening.action(for: .wrapperOfGoneDelegate, roomPlanCaptures: true), .leave)
    }

    func testWhileRoomPlanCapturesItsDelegateIsUnwrappedNotWrapped() {
        XCTAssertEqual(SessionListening.action(for: .wrapperOfLiveDelegate, roomPlanCaptures: true), .unwrap)
        XCTAssertEqual(SessionListening.action(for: .other, roomPlanCaptures: true), .keep)
        XCTAssertEqual(SessionListening.action(for: .none, roomPlanCaptures: true), .keep)
    }

    func testOutsideACaptureNothingChanges() {
        for delegate in [SessionListening.Delegate.none, .recorder, .wrapperOfLiveDelegate, .wrapperOfGoneDelegate, .other] {
            XCTAssertEqual(SessionListening.action(for: delegate, roomPlanCaptures: false), SessionListening.action(for: delegate))
        }
    }
}
