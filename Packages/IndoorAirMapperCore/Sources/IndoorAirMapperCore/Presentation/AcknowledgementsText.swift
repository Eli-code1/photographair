import Foundation

/// What Settings shows under Acknowledgements: the CAiMIRA port and its license, and the trademarks. Task
/// b104: the sections of Apple's MobileCLIP model and code went with the model (docs/MOBILECLIP.md).
public enum AcknowledgementsText {
    public static let title = "Acknowledgements"
    /// Task 84a: the attribution for the Apache License, Version 2.0 (docs/CAIMIRA.md). Task b100: CERN's own
    /// copyright line, word for word, and that the port was changed (Apache 4(b)). CAiMIRA 4.19.0 has no NOTICE file.
    public static let caimiraSection = "CAiMIRA airborne risk model"
    public static let caimiraNotice = "The airborne infection risk model in \(AppIdentity.screenName) is a Swift port of CAiMIRA (CERN Airborne Model for Indoor Risk Assessment), version 4.19.0, changed in a few places. © Copyright 2020 CERN. All rights not expressly granted are reserved. Licensed under the Apache License, Version 2.0 (below)."
    /// The license file in the app: CERN's own LICENSE of 4.19.0, then the full Apache License 2.0 text.
    public static let caimiraLicenseFile = "CAiMIRA-LICENSE"
    public static let caimiraUse = "\(AppIdentity.screenName) changed it in a few places, so its answers aren't CERN's: the fresh air fit starts from your first reading, and the app gives no number when the readings can't support one. The rest was checked against CAiMIRA's own results."
    /// Audit REV-8, the owner's choice (2026-11-25): the two RF-DETR Nano models the app carries, the vent model and the
    /// people check's. RF-DETR's LICENSE (rfdetr 1.12.1) is Apache 2.0 with Roboflow's line "Copyright 2025 Roboflow,
    /// Inc."; it has no NOTICE file. Its code names the work it is built on, each under Apache 2.0, kept here with its
    /// owner. Only on this page, never on a scan or vent screen.
    public static let rfdetrSection = "RF-DETR object models"
    public static let rfdetrNotice = "\(AppIdentity.screenName) carries two RF-DETR Nano models by Roboflow: one for vents, trained further for this app, and one that looks for people in pictures, with its standard weights. RF-DETR: Copyright 2025 Roboflow, Inc. Licensed under the Apache License, Version 2.0 (below). It is built on LW-DETR (Baidu), DETR (Facebook), Conditional DETR (Microsoft), Deformable DETR (SenseTime) and DINOv2 (Meta), each under the Apache License, Version 2.0."
    /// The pictures the weights learned from, credited as their licenses ask.
    public static let rfdetrPictures = "The people model's weights were trained on the COCO pictures (labels by the COCO Consortium, CC BY 4.0). The vent model also learned from public pictures of Open Images (CC BY 2.0) and of COCO."
    /// The license file in the app: RF-DETR's own LICENSE of version 1.12.1, as it ships.
    public static let rfdetrLicenseFile = "RF-DETR-LICENSE"
    /// Build 87: the owners of the other companies' names the screens use, as each owner asks them
    /// written (Apple's trademark list; SAF Tehnika's US registration of ARANET), and that the app has
    /// no tie to them. Plain names only: the app shows no one's logo.
    public static let trademarksSection = "Trademarks"
    public static let trademarksNotice = "Apple, iPad, iPad Pro, iPhone, Mac, Swift and TestFlight are trademarks of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc., registered in the U.S. and other countries and regions. Apple Intelligence is a trademark of Apple Inc. Aranet and Aranet4 are trademarks of SAF Tehnika JSC. The Bluetooth word mark is a registered trademark owned by Bluetooth SIG, Inc. Wi-Fi is a registered trademark of Wi-Fi Alliance. LabKey is a trademark of LabKey Corporation. Other names belong to their owners."
    public static let trademarksUse = "\(AppIdentity.screenName) isn't made, endorsed or sponsored by any of these companies or by CERN. It names them only to say what it works with or what it's built on."
    /// The owner, 2026-11-18: the license file is wrapped at 80 columns for a terminal, so on a screen each line broke
    /// in two. The screen shows it as paragraphs: blank lines part them, and the lines of one paragraph join with a space.
    public static func paragraphs(of text: String) -> [String] {
        var paragraphs: [String] = []
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !lines.isEmpty { paragraphs.append(lines.joined(separator: " ")) }
                lines = []
            } else {
                lines.append(line)
            }
        }
        if !lines.isEmpty { paragraphs.append(lines.joined(separator: " ")) }
        return paragraphs
    }

    /// When a license file is missing from the app, which a correct build never is.
    public static let licenseUnreadable = "The license text didn't open in this copy of the app. Reinstall the app to see it."
}
