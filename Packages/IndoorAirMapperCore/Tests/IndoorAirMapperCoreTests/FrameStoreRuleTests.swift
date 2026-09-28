import XCTest
@testable import IndoorAirMapperCore

/// Whether a position (or a photo's camera pose) taken earlier may be stored now. Stand-in for
/// `PendingPositionRule` until the frame generation token reaches this branch.
final class FrameStoreRuleTests: XCTestCase {
    func testStoredOnlyWhenVerifiedNowAndWithoutAChangeSinceTheAim() {
        XCTAssertNil(FrameStoreRule.refusal(takenAt: 3, verifiedChanges: 3, isVerifiedNow: true, frameMessage: nil))
    }

    func testRefusedWhileNotVerified() {
        XCTAssertEqual(FrameStoreRule.refusal(takenAt: 3, verifiedChanges: 4, isVerifiedNow: false, frameMessage: "Checking."), "Checking.\n\nNothing was saved.")
        XCTAssertEqual(FrameStoreRule.refusal(takenAt: 3, verifiedChanges: 3, isVerifiedNow: false, frameMessage: nil), FrameStoreRule.notVerifiedMessage)
    }

    /// Verified, lost, and verified again in between: the position may be in the old frame.
    func testRefusedAfterAnyChangeSinceTheAimEvenIfVerifiedAgain() {
        XCTAssertEqual(FrameStoreRule.refusal(takenAt: 3, verifiedChanges: 5, isVerifiedNow: true, frameMessage: nil), FrameStoreRule.changedSinceAimMessage)
    }

    func testAPositionTakenWhileNotVerifiedIsNeverStored() {
        XCTAssertEqual(FrameStoreRule.refusal(takenAt: nil, verifiedChanges: 3, isVerifiedNow: true, frameMessage: nil), FrameStoreRule.changedSinceAimMessage)
    }

    /// No "tracking", "limited", or "frame" on screen (owner: people will not know what it means).
    func testScreenTextsAvoidTechnicalWords() {
        for text in [FrameStoreRule.changedSinceAimMessage, FrameStoreRule.notVerifiedMessage, FrameStoreRule.cannotPlaceNowMessage, FrameStoreRule.uncertainPositionNote] {
            for word in ["tracking", "limited", "frame"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertEqual(FrameStoreRule.uncertainPositionNote, "The iPad was not sure of its position when you marked this. Mark it again if the spot looks off.")
        XCTAssertEqual(FrameStoreRule.cannotPlaceNowMessage, "Marking is not possible right now. Move the iPad slowly and look around the room.")
    }

    func testMessagesArePlain() {
        XCTAssertEqual(FrameStoreRule.changedSinceAimMessage, "The iPad lost its position in the room after you aimed, so this position may be wrong. Nothing was saved. Aim again.")
        XCTAssertEqual(FrameStoreRule.notVerifiedMessage, "The iPad's position in the room is not confirmed right now. Nothing was saved.")
    }
}
