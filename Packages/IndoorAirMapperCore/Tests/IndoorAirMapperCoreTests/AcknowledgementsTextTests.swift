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

    /// Task 84a: the Apache 2.0 NOTICE line for the CAiMIRA port names the model, CERN and the license.
    func testTheCaimiraNoticeNamesTheModelItsAuthorsAndTheLicense() {
        XCTAssertEqual(AcknowledgementsText.caimiraSection, "CAiMIRA airborne risk model")
        for word in ["CAiMIRA", "CERN", "Apache License, Version 2.0", "4.19.0"] {
            XCTAssertTrue(AcknowledgementsText.caimiraNotice.contains(word), word)
        }
        XCTAssertTrue(AcknowledgementsText.caimiraUse.contains("Swift"))
    }

    /// Build 87: every other company's name a screen uses has its owner, and the app claims no tie to them.
    func testTheTrademarksNameEachOwnerAndNoTie() {
        XCTAssertEqual(AcknowledgementsText.trademarksSection, "Trademarks")
        for word in ["Apple", "iPad", "Mac", "App Store", "TestFlight", "Apple Inc.", "registered in the U.S. and other countries and regions",
                     "Aranet", "Aranet4", "SAF Tehnika", "Bluetooth", "Bluetooth SIG, Inc.", "Wi-Fi", "Wi-Fi Alliance", "LabKey", "LabKey Corporation"] {
            XCTAssertTrue(AcknowledgementsText.trademarksNotice.contains(word), word)
        }
        for word in ["PhotographAir", "isn't made", "endorsed", "CERN"] {
            XCTAssertTrue(AcknowledgementsText.trademarksUse.contains(word), word)
        }
    }

    func testTheLinesArePlainInformationInSettings() {
        XCTAssertEqual(AppMessage.settingsAcknowledgements.kind, .information)
        XCTAssertEqual(AppMessage.settingsAcknowledgements.place, .settings)
        XCTAssertEqual(AppMessage.settingsAcknowledgements.texts, [
            AcknowledgementsText.modelNotice, AcknowledgementsText.modelUse, AcknowledgementsText.codeUse,
            AcknowledgementsText.caimiraNotice, AcknowledgementsText.caimiraUse, AcknowledgementsText.licenseUnreadable,
            AcknowledgementsText.trademarksNotice, AcknowledgementsText.trademarksUse,
        ])
        for text in AppMessage.settingsAcknowledgements.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }
}
