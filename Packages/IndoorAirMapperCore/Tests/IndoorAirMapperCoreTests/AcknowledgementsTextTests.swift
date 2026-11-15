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
        XCTAssertTrue(AcknowledgementsText.caimiraNotice.contains("Swift"))
    }

    /// Task b100 (N1 to N3): the notice says the port was changed, repeats CERN's own copyright line, and the
    /// license text ships as a file; the use line says what changed and drops "university research only".
    func testTheCaimiraNoticeSaysTheCopyWasChangedAndKeepsCERNsCopyrightLine() {
        XCTAssertTrue(AcknowledgementsText.caimiraNotice.contains("changed in a few places"))
        XCTAssertTrue(AcknowledgementsText.caimiraNotice.contains("\u{00A9} Copyright 2020 CERN. All rights not expressly granted are reserved."))
        XCTAssertTrue(AcknowledgementsText.caimiraNotice.contains("Apache License, Version 2.0 (below)"))
        XCTAssertTrue(AcknowledgementsText.caimiraUse.contains("changed it in a few places"))
        XCTAssertTrue(AcknowledgementsText.caimiraUse.contains("checked against CAiMIRA's own results"))
        XCTAssertFalse(AcknowledgementsText.caimiraUse.contains("checked number by number against the original"))
        XCTAssertFalse(AcknowledgementsText.caimiraUse.contains("university research only"))
        XCTAssertEqual(AcknowledgementsText.caimiraLicenseFile, "CAiMIRA-LICENSE")
    }

    /// Task b100 (N4, N5): the Apple names the screens use, Apple Intelligence on its own as a trademark
    /// that isn't registered, and the use line fits what the app is built on.
    func testTheTrademarksNameEveryAppleMarkTheScreensUse() {
        let notice = AcknowledgementsText.trademarksNotice
        XCTAssertTrue(notice.contains("Apple, iPad, iPad Pro, iPhone, Mac, Swift and TestFlight are trademarks of Apple Inc., registered in the U.S. and other countries and regions."))
        XCTAssertTrue(notice.contains("App Store is a service mark of Apple Inc., registered in the U.S. and other countries and regions."))
        XCTAssertTrue(notice.contains("Apple Intelligence is a trademark of Apple Inc."))
        XCTAssertFalse(notice.contains("Apple Intelligence is a trademark of Apple Inc., registered"))
        for plural in ["iPads", "iPhones", "iPad's", "iPhone's", "Apple's"] {
            XCTAssertFalse(notice.contains(plural), plural)
        }
        XCTAssertTrue(AcknowledgementsText.trademarksUse.contains("what it works with or what it's built on"))
        XCTAssertFalse(AcknowledgementsText.trademarksUse.contains("their products"))
    }

    func testAMissingLicenseFileSaysWhatToDo() {
        XCTAssertEqual(AcknowledgementsText.licenseUnreadable,
                       "The license text didn't open in this copy of the app. Reinstall it from TestFlight to see it.")
    }

    /// The license file ships in the app, with the Apache text in full.
    func testTheCaimiraLicenseFileIsInTheAppAndComplete() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("IndoorAirMapper/Resources/CAiMIRA-LICENSE.txt")
        let text = try String(contentsOf: file, encoding: .utf8)
        for part in ["Copyright 2020 CERN. All rights not expressly granted are reserved.", "Apache License", "Version 2.0, January 2004",
                     "4. Redistribution.", "END OF TERMS AND CONDITIONS"] {
            XCTAssertTrue(text.contains(part), part)
        }
        XCTAssertFalse(text.contains("\u{2014}"))
    }

    /// Build 87: every other company's name a screen uses has its owner, and the app claims no tie to them.
    func testTheTrademarksNameEachOwnerAndNoTie() {
        XCTAssertEqual(AcknowledgementsText.trademarksSection, "Trademarks")
        for word in ["Apple", "iPad", "iPad Pro", "iPhone", "Swift", "Apple Intelligence", "Mac", "App Store", "TestFlight", "Apple Inc.", "registered in the U.S. and other countries and regions",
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
