import XCTest
@testable import IndoorAirMapperCore

/// Audit ANNO-8: every message of the camera screen showed under the title "Not Placed", also over a move that was
/// saved; and a save that failed said "try again" twice.
final class AnnotateMessageTitleTests: XCTestCase {
    func testEachMessageHasATitleThatFitsIt() {
        XCTAssertEqual(AnnotateAlert.ventMoved(VentRelocation.movedToDifferentSurfaceMessage).title, "Vent Moved")
        XCTAssertEqual(AnnotateAlert.couldNotRead(AppWords.placedNotReadable("the file is damaged")).title, "Couldn't Read")
        XCTAssertEqual(AnnotateAlert.notSaved(AnnotateSaveFailure.message(for: PersistenceError.writeFailed(file: "annotations.json", reason: "the disk is full"))).title, "Not Saved")
        XCTAssertEqual(AnnotateAlert.noPhoto(PhotoFormText.noPictureTaken).title, "No Picture Taken")
        XCTAssertEqual(AnnotateAlert.notPlaced(AnnotateMarkingTexts.cannotPlaceNowMessage).title, AppWords.notPlacedTitle)
    }

    /// Review of task 98, minor 6: the camera screen's two picture messages and VoiceOver's name for the picture say
    /// "picture", the app's one word for it, and come from the package so the word checks read them.
    func testThePictureMessagesSayPicture() {
        XCTAssertEqual(PhotoFormText.noPictureTaken, "The camera isn't running, so no picture was taken. Wait until the camera view appears and try again.")
        XCTAssertEqual(PhotoFormText.pictureNotEncoded, "The iPad couldn't turn the camera's view into a picture, so nothing was saved. The room is still saved. Try again.")
        XCTAssertEqual(PhotoFormText.pictureLabel, "The picture")
        for text in [AnnotateMessageTitle.noPhoto, PhotoFormText.noPictureTaken, PhotoFormText.pictureNotEncoded, PhotoFormText.pictureLabel] {
            XCTAssertFalse(text.lowercased().contains("photo"), text)
            XCTAssertTrue(AppMessage.annotationWords.texts.contains(text), text)
        }
    }

    // Review of task 95, Low 4: the title was picked by matching the text, so any message with "photo" in it read
    // "No Photo Taken". The title is now chosen where the message is set, and the text never changes it.
    func testTheTitleComesFromWhereTheMessageIsSetNotFromItsWords() {
        let refusal = "Placing is paused while the iPad checks its position, so the photo wasn't saved."
        XCTAssertEqual(AnnotateAlert.notPlaced(refusal).title, AppWords.notPlacedTitle)
        XCTAssertEqual(AnnotateAlert.notSaved("Take the photo again.").title, "Not Saved")
        XCTAssertEqual(AnnotateAlert.notPlaced(refusal).text, refusal)
    }

    // Low 4: a damaged file or one from a newer app named the file ("annotations.json couldn't be read ...").
    func testASaveFailureNeverNamesTheFile() {
        for error in [PersistenceError.corruptFile(file: "annotations.json"), .unsupportedSchemaVersion(found: 9, file: "annotations.json"),
                      .writeFailed(file: "annotations.json", reason: "the disk is full")] {
            let text = AnnotateSaveFailure.message(for: error)
            XCTAssertFalse(text.contains(".json"), text)
            XCTAssertTrue(text.hasPrefix("The change couldn't be saved"), text)
            XCTAssertLessThanOrEqual(text.lowercased().components(separatedBy: "try again").count - 1, 1, text)
            XCTAssertFalse(text.contains("\u{2014}"))
        }
    }

    func testASaveFailureSaysTryAgainOnce() {
        for error in [PersistenceError.writeFailed(file: "annotations.json", reason: "the disk is full"), .invalidData(reason: "the size isn't a number")] {
            let text = AnnotateSaveFailure.message(for: error)
            XCTAssertEqual(text.lowercased().components(separatedBy: "try again").count - 1, 1, text)
            XCTAssertFalse(text.contains("\u{2014}"))
        }
        let other = AnnotateSaveFailure.message(for: CocoaError(.fileWriteUnknown))
        XCTAssertTrue(other.hasPrefix("The change couldn't be saved"), other)
        XCTAssertEqual(other.lowercased().components(separatedBy: "try again").count - 1, 1, other)
    }
}
