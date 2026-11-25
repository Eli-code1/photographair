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

    /// Audit PRES-13: Apple's own text stays out of the screen (it goes to the flight recorder).
    func testAnUnknownErrorIsSaidInTheAppsWords() {
        XCTAssertEqual(ScanFailureCause.other("The operation couldn’t be completed.").scanError, .roomProcessingFailed(reason: "the room scanner stopped"))
    }

    func testTheWholeMessageSaysTheReasonThatTheProjectIsSavedAndWhatToDo() throws {
        let message = try XCTUnwrap(ScanFailureCause.deviceTooHot.scanError.errorDescription)
        XCTAssertEqual(message, "The room scan couldn't be processed (the iPad was too hot to keep scanning). Try scanning the room again; your project is still saved.")
    }
}
