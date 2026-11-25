import XCTest
@testable import IndoorAirMapperCore

/// Task b106 (polish pass): the texts of Review in 3D and the camera screen that were written in the views.
final class ReviewScreenTextTests: XCTestCase {
    func testTheTextsReadAsTheOwnerWrites() {
        XCTAssertEqual(ReviewScreenText.deleteMessage, "This removes it from the saved room. It can't be undone.")
        XCTAssertEqual(ReviewScreenText.spotHasNothingBelow, "Nothing on the room model is under this spot, so it can't go there. Tap a surface instead.")
        XCTAssertEqual(ReviewScreenText.pickASpotFirst, "Pick a spot on the room model or in the list first.")
        XCTAssertEqual(ReviewScreenText.pictureNotLoaded, "The picture couldn't be loaded.")
        XCTAssertEqual(ReviewScreenText.doorGuessNote, "The scan doesn't show which side the hinges are on or which way the door swings, so the drawing guesses. These buttons change the guess.")
        XCTAssertEqual(ReviewScreenText.placedOnTheModelNote, "Placed on the room model, which gives the height.")
        XCTAssertEqual(PhotoFormText.poseNotSaved, "The camera position isn't saved with this picture because the iPad wasn't sure where it was in the room.")
    }

    func testNoTextHasAColonADashOrAStiffNot() {
        for text in ReviewScreenText.allTexts + PhotoFormText.allTexts {
            XCTAssertFalse(text.contains(":"), text)
            XCTAssertFalse(text.contains("\u{2014}") || text.contains("\u{2013}"), text)
            for stiff in ["cannot", "could not", "does not", "is not", "was not", "please", "!"] {
                XCTAssertFalse(text.lowercased().contains(stiff), "\(stiff) in: \(text)")
            }
        }
    }

    func testTheTableReadsTheTexts() {
        let review = AppMessage.reviewWords.texts
        for text in ReviewScreenText.allTexts {
            XCTAssertTrue(review.contains(text), text)
        }
        XCTAssertTrue(AppMessage.annotationWords.texts.contains(PhotoFormText.poseNotSaved))
        XCTAssertTrue(AppMessage.annotationWords.texts.contains(ReviewScreenText.deleteMessage))
    }
}
