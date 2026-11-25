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
        XCTAssertEqual(cause.scanError, .roomProcessingFailed(reason: "the room scanner stopped for a reason it didn't name"))
        XCTAssertFalse(cause.scanError.errorDescription?.contains("Tracking") ?? true)
        XCTAssertEqual(cause.recorderText, "Tracking failed: relocalize the frame.")
        XCTAssertNil(ScanFailureCause.deviceTooHot.recorderText)
    }

    func testTheWholeMessageSaysTheReasonThatTheProjectIsSavedAndWhatToDo() throws {
        let message = try XCTUnwrap(ScanFailureCause.deviceTooHot.scanError.errorDescription)
        XCTAssertEqual(message, "The room scan couldn't be processed (the iPad was too hot to keep scanning). Try scanning the room again; your project is still saved.")
    }
}
