import IndoorAirMapperCore
import XCTest

/// Audit PRES-13: one word for pictures, no "Not available" as a value, Apple's own error text never on a screen.
final class TextRuleSlipsTests: XCTestCase {
    func testPicturesAreCalledPictures() {
        XCTAssertEqual(AnnotateSaveFeedback.text(for: .photo), "Saved: picture")
        XCTAssertEqual(AnnotateSaveFeedback.counts(RoomAnnotations(roomID: UUID())), "0 samplers, 0 vents, 0 pictures")
        XCTAssertEqual(ExportSummaryFormatter.counts(roomCount: 1, samplerCount: 0, hvacCount: 0, photoCount: 1), "1 room, 0 samplers, 0 vents, 1 picture")
        XCTAssertEqual(PictureReviewGroup.Kind.photo.title, "Your pictures")
        for text in AppMessage.allCases.flatMap(\.texts) {
            XCTAssertNil(text.range(of: #"\bphotos?\b"#, options: [.regularExpression, .caseInsensitive]), text)
        }
    }

    func testAMissingValueIsNotKnown() {
        XCTAssertEqual(ReviewInspectorFormatter.distance(nil), "Not known")
        for text in AppMessage.allCases.flatMap(\.texts) {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("not available"), text)
        }
    }

    /// Audit PRES-13, back after the second review of task 99 (M1): a vent that is gone is called a vent, never an
    /// "HVAC feature", and one answered Not a Vent is named by its button.
    func testAVentThatIsGoneIsCalledAVent() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store)
        let editor = AnnotationEditor(store: store, projectID: bundle.project.id, roomID: bundle.room.id)
        do {
            try await editor.deleteHVAC(id: UUID())
            XCTFail("a vent that isn't there can't be deleted")
        } catch {
            let message = AnnotateSaveFailure.message(for: error)
            XCTAssertEqual(message, "The change couldn't be saved: the vent could not be found. It may have been removed already, so nothing was changed.")
            XCTAssertFalse(message.lowercased().contains("feature"), message)
        }
        do {
            _ = try await editor.restoreRejectedCandidate(id: UUID())
            XCTFail("a vent that was never answered Not a Vent can't be brought back")
        } catch {
            let message = AnnotateSaveFailure.message(for: error)
            XCTAssertEqual(message, "The change couldn't be saved: the vent answered Not a Vent could not be found. It may have been removed already, so nothing was changed.")
        }
        // Second review of task 99 (M6): a thing that is gone has no value to correct, and its text sits in the camera
        // screen's case of the table with the other failed saves.
        XCTAssertTrue(AppMessage.annotationWords.texts.contains { $0.contains("could not be found. It may have been removed already") })
    }

    func testAnErrorTheAppHasNoWordsForIsSaidInTheAppsWords() {
        let apple = "World tracking failed with code 102."
        let description = ScanFailureCause.other(apple).scanError.errorDescription ?? ""
        XCTAssertFalse(description.contains(apple), description)
        XCTAssertFalse(description.lowercased().contains("tracking"), description)
        XCTAssertEqual(ScanFailureCause.other(apple).scanError, ScanFailureCause.other("anything else").scanError, "one sentence for every unknown error")
        XCTAssertEqual(ScanFailureCause.other(apple).recorderText, apple, "Apple's words go to the flight recorder")
        XCTAssertNil(ScanFailureCause.internalError.recorderText)
    }
}
