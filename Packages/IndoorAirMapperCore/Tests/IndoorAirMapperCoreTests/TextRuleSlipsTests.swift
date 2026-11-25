import IndoorAirMapperCore
import XCTest

/// Audit PRES-13: one word for pictures, no "Not available" as a value, Apple's own error text never on a screen,
/// and the consent screen's facts true on an iPhone too.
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

    func testAnErrorTheAppHasNoWordsForIsSaidInTheAppsWords() {
        let apple = "World tracking failed with code 102."
        let description = ScanFailureCause.other(apple).scanError.errorDescription ?? ""
        XCTAssertFalse(description.contains(apple), description)
        XCTAssertFalse(description.lowercased().contains("tracking"), description)
        XCTAssertEqual(ScanFailureCause.other(apple).scanError, ScanFailureCause.other("anything else").scanError, "one sentence for every unknown error")
        XCTAssertEqual(ScanFailureCause.other(apple).recorderText, apple, "Apple's words go to the flight recorder")
        XCTAssertNil(ScanFailureCause.internalError.recorderText)
    }

    func testTheConsentScreenNamesTheDeviceItRunsOn() {
        XCTAssertEqual(ConsentText.rows(device: "iPad"), ConsentText.rows, "the iPad's texts are as before")
        XCTAssertEqual(ConsentText.settingsOffFooter(device: "iPad"), ConsentText.settingsOffFooter)
        let iPhone = ConsentText.rows(device: "iPhone").flatMap { [$0.title, $0.text] } + [ConsentText.settingsOffFooter(device: "iPhone")]
        for text in iPhone {
            XCTAssertFalse(text.contains("iPad"), text)
        }
        XCTAssertTrue(iPhone.contains { $0.contains("this iPhone's name, model and ID") })
        XCTAssertEqual(ConsentText.deviceWord(model: "iPhone"), "iPhone")
        XCTAssertEqual(ConsentText.deviceWord(model: "iPad"), "iPad")
        XCTAssertEqual(ConsentText.deviceWord(model: "iPod touch"), "iPad", "anything else keeps the app's one name")
    }

    /// The camera screen's message when a vent was gone says "vent", never "HVAC feature".
    func testAVentThatIsGoneIsCalledAVent() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store)
        let editor = AnnotationEditor(store: store, projectID: bundle.project.id, roomID: bundle.room.id)
        do {
            try await editor.deleteHVAC(id: UUID())
            XCTFail("a vent that isn't there can't be deleted")
        } catch let error as PersistenceError {
            XCTAssertEqual(error, .invalidData(reason: "the vent could not be found."))
            XCTAssertFalse(AnnotateSaveFailure.message(for: error).lowercased().contains("feature"))
        }
    }
}
