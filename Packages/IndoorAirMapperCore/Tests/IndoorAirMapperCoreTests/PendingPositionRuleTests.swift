import XCTest
@testable import IndoorAirMapperCore

/// A position found by a raycast waits in a form until the user taps Save. In that time the
/// session can be interrupted and verified again, or a new scan can begin. The waiting position
/// is then in a frame that no longer exists, and storing it would put a marker at a wrong place
/// without any sign of it (field finding 2).
final class PendingPositionRuleTests: XCTestCase {
    private let room = UUID()
    private let otherRoom = UUID()

    private func state(room: UUID? = nil, generation: Int = 3, epoch: Int = 7, verified: Bool = true) -> FrameGenerationState {
        FrameGenerationState(roomID: room ?? self.room, scanGeneration: generation, verificationEpoch: epoch, isFrameVerified: verified)
    }

    // MARK: Taking a token

    func testTokenCarriesTheRoomTheScanAndTheVerificationItCameFrom() throws {
        let token = try XCTUnwrap(state().token(for: room))
        XCTAssertEqual(token, FrameGenerationToken(roomID: room, scanGeneration: 3, verificationEpoch: 7))
    }

    func testNoTokenWhileTheFrameIsNotVerified() {
        XCTAssertNil(state(verified: false).token(for: room))
    }

    func testNoTokenWhenTheSessionHoldsAnotherRoomOrNone() {
        XCTAssertNil(state().token(for: otherRoom))
        let noRoom = FrameGenerationState(roomID: nil, scanGeneration: 3, verificationEpoch: 7, isFrameVerified: true)
        XCTAssertNil(noRoom.token(for: room))
    }

    // MARK: The rule

    func testPositionMayBeStoredWhenNothingChangedSinceItWasTaken() throws {
        let token = try XCTUnwrap(state().token(for: room))
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state()), .store)
        XCTAssertTrue(PendingPositionRule.mayStore(token, now: state()))
    }

    func testPositionWithoutATokenIsRefused() {
        XCTAssertEqual(PendingPositionRule.decision(for: nil, now: state()), .refuse(.takenWhileNotVerified))
        XCTAssertFalse(PendingPositionRule.mayStore(nil, now: state()))
    }

    func testPositionIsRefusedWhenTheSessionHoldsAnotherRoomOrNone() throws {
        let token = try XCTUnwrap(state().token(for: room))
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state(room: otherRoom)), .refuse(.otherRoom))
        let noRoom = FrameGenerationState(roomID: nil, scanGeneration: 3, verificationEpoch: 7, isFrameVerified: true)
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: noRoom), .refuse(.otherRoom))
    }

    func testPositionIsRefusedAfterANewScanOfTheSameRoom() throws {
        let token = try XCTUnwrap(state().token(for: room))
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state(generation: 4)), .refuse(.newScan))
        // A generation can only go up, but a token must never be accepted because a number happens to be lower.
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state(generation: 2)), .refuse(.newScan))
    }

    func testPositionIsRefusedWhileTheFrameIsNotVerified() throws {
        let token = try XCTUnwrap(state().token(for: room))
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state(verified: false)), .refuse(.frameNotVerified))
    }

    func testPositionIsRefusedWhenTheFrameWasVerifiedAgainSinceItWasTaken() throws {
        // Field finding 2: the camera was off for a moment, the frame was confirmed again, and the
        // position that had waited in the form was 1.2 m from where the user had aimed.
        var session = state()
        let token = try XCTUnwrap(session.token(for: room))

        session.isFrameVerified = false
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: session), .refuse(.frameNotVerified))

        session.verificationEpoch = FrameVerificationEpoch.next(after: session.verificationEpoch, wasVerified: false, isVerified: true)
        session.isFrameVerified = true
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: session), .refuse(.frameInterrupted))

        // A position taken now, in the confirmed frame, is good again.
        let fresh = try XCTUnwrap(session.token(for: room))
        XCTAssertEqual(PendingPositionRule.decision(for: fresh, now: session), .store)
    }

    func testTheFirstReasonThatAppliesIsReported() throws {
        let token = try XCTUnwrap(state().token(for: room))
        let everythingChanged = FrameGenerationState(roomID: otherRoom, scanGeneration: 9, verificationEpoch: 9, isFrameVerified: false)
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: everythingChanged), .refuse(.otherRoom))
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state(generation: 9, epoch: 9, verified: false)), .refuse(.newScan))
        XCTAssertEqual(PendingPositionRule.decision(for: token, now: state(epoch: 9, verified: false)), .refuse(.frameNotVerified))
    }

    // MARK: Counting verifications

    func testEpochGoesUpOnlyWhenTheFrameBecomesVerified() {
        XCTAssertEqual(FrameVerificationEpoch.next(after: 4, wasVerified: false, isVerified: true), 5)
        XCTAssertEqual(FrameVerificationEpoch.next(after: 4, wasVerified: true, isVerified: true), 4)
        XCTAssertEqual(FrameVerificationEpoch.next(after: 4, wasVerified: true, isVerified: false), 4)
        XCTAssertEqual(FrameVerificationEpoch.next(after: 4, wasVerified: false, isVerified: false), 4)
    }

    func testEpochDoesNotOverflow() {
        XCTAssertEqual(FrameVerificationEpoch.next(after: .max, wasVerified: false, isVerified: true), .max)
    }

    // MARK: What the user is told

    func testEveryRefusalHasAPlainMessage() {
        for refusal in PendingPositionRefusal.allCases {
            let message = PendingPositionRule.message(for: refusal)
            XCTAssertFalse(message.isEmpty, "\(refusal)")
            XCTAssertTrue(message.hasSuffix("."), "\(refusal)")
            XCTAssertFalse(message.contains("\u{2014}"), "\(refusal): no em dashes in text for the user")
            XCTAssertTrue(message.contains("not saved"), "\(refusal): the user must learn that nothing was stored")
            XCTAssertFalse(message.lowercased().contains("generation"), "\(refusal): no internal words")
            XCTAssertFalse(message.lowercased().contains("token"), "\(refusal): no internal words")
        }
    }

    func testMessagesTellApartANewScanFromAnInterruption() {
        XCTAssertNotEqual(PendingPositionRule.message(for: .newScan), PendingPositionRule.message(for: .frameInterrupted))
        XCTAssertEqual(PendingPositionRule.message(for: .takenWhileNotVerified), PendingPositionRule.message(for: .frameNotVerified))
    }
}
