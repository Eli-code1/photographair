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
