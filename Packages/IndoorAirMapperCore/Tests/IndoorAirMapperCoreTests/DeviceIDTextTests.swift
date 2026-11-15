import XCTest
@testable import IndoorAirMapperCore

/// Task b98 (privacy review N7): the iPad's ID in Settings, under Sync, with a Copy button, so a person can send it with
/// a request to delete what this iPad sent to the lab.
final class DeviceIDTextTests: XCTestCase {
    func testTheRowTheButtonAndTheFooter() {
        XCTAssertEqual(DeviceIDText.rowLabel, "iPad ID")
        XCTAssertEqual(DeviceIDText.copyButton, "Copy")
        XCTAssertEqual(DeviceIDText.footer, "Send this ID with any request to delete what this iPad sent to the lab.")
    }

    func testTheButtonIsInTitleCase() {
        for word in DeviceIDText.copyButton.split(separator: " ") {
            XCTAssertTrue(word.first?.isUppercase == true, String(word))
        }
    }

    func testTheTextsAreAMessageOfSettings() {
        XCTAssertEqual(AppMessage.settingsDeviceID.texts, DeviceIDText.allTexts)
        XCTAssertEqual(AppMessage.settingsDeviceID.kind, .information)
        XCTAssertEqual(AppMessage.settingsDeviceID.place, .settings)
    }

    func testTheTextsAreCalm() {
        for text in DeviceIDText.allTexts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
        }
    }
}
