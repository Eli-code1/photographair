import XCTest
@testable import IndoorAirMapperCore

/// What the user reads when a room scan fails. The texts are the ones the app had before the
/// causes moved into the package, letter for letter.
final class ScanFailureCauseTests: XCTestCase {
    func testCausesWithAnErrorOfTheirOwn() {
        XCTAssertEqual(ScanFailureCause.trackingFailed.scanError, .trackingFailed)
        XCTAssertEqual(ScanFailureCause.deviceNotSupported.scanError, .unsupportedDevice)
    }

    func testCausesThatGiveAReason() {
        let reasons: [(ScanFailureCause, String)] = [
            (.areaTooLarge, "the scanned area was too large"),
            (.deviceTooHot, "the iPad was too hot to keep scanning"),
            (.notEnoughScanned, "not enough of the room was scanned"),
            (.internalError, "the room scanner reported an internal error"),
        ]
        for (cause, reason) in reasons {
            XCTAssertEqual(cause.scanError, .roomProcessingFailed(reason: reason), "\(cause)")
        }
    }

    /// Audit PRES-13: an error the app has no words for gets the app's own sentence; Apple's text (which can carry any
    /// wording) goes only to the flight recorder.
    func testAnUnknownErrorGetsTheAppsOwnWords() {
        let cause = ScanFailureCause.other("Tracking failed: relocalize the frame.")
        XCTAssertEqual(cause.scanError, .roomProcessingFailed(reason: ScanFailureCause.unknownReason))
        XCTAssertEqual(ScanFailureCause.unknownReason, "the room scanner stopped")
        XCTAssertFalse(cause.scanError.errorDescription?.contains("Tracking") ?? true)
        XCTAssertEqual(cause.recorderText, "Tracking failed: relocalize the frame.")
        XCTAssertNil(ScanFailureCause.deviceTooHot.recorderText)
    }

    func testTheWholeMessageSaysTheReasonThatTheProjectIsSavedAndWhatToDo() throws {
        let message = try XCTUnwrap(ScanFailureCause.deviceTooHot.scanError.errorDescription)
        XCTAssertEqual(message, "The room scan couldn't be processed (the iPad was too hot to keep scanning). Try scanning the room again; your project is still saved.")
    }

    /// Review of task 98, minor 7: the sentence for an error the app has no words for is in the message table, so the
    /// word checks read it, with every other reason the scan names.
    func testEveryScanFailureSentenceIsInTheTable() throws {
        let causes: [ScanFailureCause] = [.trackingFailed, .deviceNotSupported, .areaTooLarge, .deviceTooHot, .notEnoughScanned, .internalError, .other("")]
        for cause in causes {
            let text = try XCTUnwrap(cause.scanError.errorDescription)
            XCTAssertTrue(AppMessage.scanFailed.texts.contains(text), text)
        }
    }
}
