import XCTest
@testable import IndoorAirMapperCore

/// The notices in Settings > Acknowledgements. Task b104: the MobileCLIP sections went with the model
/// (NoResearchOnlyModelTests).
final class AcknowledgementsTextTests: XCTestCase {
    func testTheTitle() {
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
                       "The license text didn't open in this copy of the app. Reinstall the app to see it.")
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
            AcknowledgementsText.caimiraNotice, AcknowledgementsText.caimiraUse, AcknowledgementsText.licenseUnreadable,
            AcknowledgementsText.rfdetrNotice, AcknowledgementsText.rfdetrPictures,
            AcknowledgementsText.trademarksNotice, AcknowledgementsText.trademarksUse,
        ])
        for text in AppMessage.settingsAcknowledgements.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }

    /// The owner, 2026-11-18: is the Acknowledgements text styled properly? The license file is wrapped at 80 columns
    /// for a terminal, so on an iPad or iPhone each line broke in two. The screen shows it as paragraphs instead.
    func testTheLicenseShowsAsParagraphsNotTerminalLines() {
        let file = "Copyright 2020 CERN. All rights not expressly granted are reserved.\n\nLicensed under the Apache License, Version 2.0 (the \"License\");\nyou may not use this file except in compliance with the License.\n\n  http://www.apache.org/licenses/LICENSE-2.0\n\n\n   1. Definitions.\n\n      \"License\" shall mean the terms\n      and conditions.\n"
        XCTAssertEqual(AcknowledgementsText.paragraphs(of: file), [
            "Copyright 2020 CERN. All rights not expressly granted are reserved.",
            "Licensed under the Apache License, Version 2.0 (the \"License\"); you may not use this file except in compliance with the License.",
            "http://www.apache.org/licenses/LICENSE-2.0",
            "1. Definitions.",
            "\"License\" shall mean the terms and conditions.",
        ])
        XCTAssertEqual(AcknowledgementsText.paragraphs(of: "\n \n"), [])
    }

    /// Audit REV-8, the owner's choice: the app carries two RF-DETR Nano models (Apache 2.0, Roboflow), the vent model and
    /// the people check's (COCO weights). The notice keeps Roboflow's copyright line, names the work RF-DETR is built on
    /// with its owners, and credits the COCO and Open Images pictures; the license text ships as a file.
    func testTheRFDETRNoticeKeepsRoboflowsLineAndCreditsTheWorkAndPictures() {
        XCTAssertEqual(AcknowledgementsText.rfdetrSection, "RF-DETR object models")
        let notice = AcknowledgementsText.rfdetrNotice
        for part in ["RF-DETR Nano", "Copyright 2025 Roboflow, Inc.", "Apache License, Version 2.0 (below)",
                     "LW-DETR (Baidu)", "DETR (Facebook)", "Conditional DETR (Microsoft)", "Deformable DETR (SenseTime)", "DINOv2 (Meta)"] {
            XCTAssertTrue(notice.contains(part), part)
        }
        for part in ["COCO", "CC BY 4.0", "Open Images", "CC BY 2.0"] {
            XCTAssertTrue(AcknowledgementsText.rfdetrPictures.contains(part), part)
        }
        XCTAssertEqual(AcknowledgementsText.rfdetrLicenseFile, "RF-DETR-LICENSE")
        for text in [notice, AcknowledgementsText.rfdetrPictures] {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            for word in ["detector", "score", "points", "tracking", "frame", "features"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertTrue(AppMessage.settingsAcknowledgements.texts.contains(notice))
        XCTAssertTrue(AppMessage.settingsAcknowledgements.texts.contains(AcknowledgementsText.rfdetrPictures))
    }

    func testTheRFDETRLicenseFileIsInTheAppWithRoboflowsLine() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("IndoorAirMapper/Resources/RF-DETR-LICENSE.txt"), encoding: .utf8)
        for part in ["Apache License", "Version 2.0, January 2004", "4. Redistribution.", "END OF TERMS AND CONDITIONS", "Copyright 2025 Roboflow, Inc."] {
            XCTAssertTrue(text.contains(part), part)
        }
    }
}
