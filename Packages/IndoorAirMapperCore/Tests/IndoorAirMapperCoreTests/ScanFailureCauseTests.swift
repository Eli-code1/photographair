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

    func testAnUnknownErrorKeepsItsOwnText() {
        XCTAssertEqual(ScanFailureCause.other("The operation couldn’t be completed.").scanError, .roomProcessingFailed(reason: "The operation couldn’t be completed."))
    }

    func testTheWholeMessageSaysTheReasonThatTheProjectIsSavedAndWhatToDo() throws {
        let message = try XCTUnwrap(ScanFailureCause.deviceTooHot.scanError.errorDescription)
        XCTAssertEqual(message, "The room scan could not be processed (the iPad was too hot to keep scanning).\n\nYour project is still saved.\n\nTry scanning the room again.")
    }
}
