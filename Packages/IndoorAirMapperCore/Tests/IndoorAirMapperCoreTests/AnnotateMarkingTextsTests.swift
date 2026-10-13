import XCTest
@testable import IndoorAirMapperCore

final class AnnotateMarkingTextsTests: XCTestCase {
    /// No "tracking", "limited", or "frame" on screen (owner: people will not know what it means).
    func testScreenTextsAvoidTechnicalWords() {
        var texts = [AnnotateMarkingTexts.cannotPlaceNowMessage, AnnotateMarkingTexts.uncertainPositionNote, AnnotateMarkingTexts.aimAgainTitle]
        texts += PendingPositionRefusal.allCases.map(PendingPositionRule.message(for:))
        for text in texts {
            for word in ["tracking", "limited", "frame"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertEqual(AnnotateMarkingTexts.uncertainPositionNote, "The iPad wasn't sure of its position when you marked this, so mark it again if the spot looks off.")
        XCTAssertEqual(AnnotateMarkingTexts.cannotPlaceNowMessage, "Marking has to wait a moment: move the iPad slowly and look around the room.")
    }

    /// The screen's promise when a waiting position is refused.
    func testEveryRefusalSaysWhatYouTypedIsKept() {
        for refusal in PendingPositionRefusal.allCases {
            XCTAssertTrue(PendingPositionRule.message(for: refusal).contains("(what you typed is kept)"), "\(refusal)")
        }
    }
}
