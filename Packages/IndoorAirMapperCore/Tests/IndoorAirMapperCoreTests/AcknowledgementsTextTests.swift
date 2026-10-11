import XCTest
@testable import IndoorAirMapperCore

/// Task 52, point 5: the duties of Apple's model license, in Settings.
final class AcknowledgementsTextTests: XCTestCase {
    /// The attribution notice the license asks for, word for word.
    func testTheNoticeIsTheOneTheLicenseAsksFor() {
        XCTAssertEqual(AcknowledgementsText.modelNotice,
                       "Apple Machine Learning Research Model is licensed under the Apple Machine Learning Research Model License Agreement.")
        XCTAssertEqual(AcknowledgementsText.title, "Acknowledgements")
    }

    func testTheLinesArePlainInformationInSettings() {
        XCTAssertEqual(AppMessage.settingsAcknowledgements.kind, .information)
        XCTAssertEqual(AppMessage.settingsAcknowledgements.place, .settings)
        XCTAssertEqual(AppMessage.settingsAcknowledgements.texts, [
            AcknowledgementsText.modelNotice, AcknowledgementsText.modelUse, AcknowledgementsText.codeUse, AcknowledgementsText.licenseUnreadable,
        ])
        for text in AppMessage.settingsAcknowledgements.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }
}
